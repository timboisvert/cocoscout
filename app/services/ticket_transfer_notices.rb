# frozen_string_literal: true

# What the holder of a transferred ticket is notified of (1.7 plan §6):
# whoever holds the ticket gets the reminder, a notice when the date moves
# or is canceled, and a notice when the ticket stops working (the buyer
# was refunded, or the ticket was canceled). The buyer's own emails go on
# as they always did; the money is the buyer's.
#
# Refunds, moves, and date changes happen in many places and write tickets
# without callbacks, so nothing here is called by them. sweep! looks at
# every transfer whose show is still ahead and compares it with what its
# holder was last notified of (TicketTransfer#notified_starts_at,
# notified_canceled, stopped_notice_at), every few minutes
# (TicketTransferSweepJob). It also sends the gifts whose day has come.
module TicketTransferNotices
  # A show this long past is no longer looked at.
  PAST = 1.day

  module_function

  def sweep!(at: Time.current)
    TicketTransfer.due(at).distinct.pluck(:token).each { |token| TicketTransfers.deliver!(token) }

    watched = TicketTransfer.live.sent.where(stopped_notice_at: nil).where("ticket_transfers.notified_starts_at > ?", at - PAST)
                            .includes(held_tickets: { ticket_listing: :show }).to_a
    watched.group_by(&:token).each_value { |transfers| look_at(transfers) }
  end

  # One person's tickets under one page: a notice for what changed.
  def look_at(transfers)
    stopped, held = transfers.partition { |transfer| transfer.current_ticket.nil? }
    canceled, going = held.partition { |transfer| transfer.current_ticket.ticket_listing.show.canceled }
    moved = going.reject { |transfer| transfer.current_ticket.ticket_listing.show.date_and_time == transfer.notified_starts_at }

    notify(stopped, stopped_notice_at: Time.current) { |ids| TicketTransferMailer.stopped(ids) }
    notify(canceled, stopped_notice_at: Time.current, notified_canceled: true) { |ids| TicketTransferMailer.date_canceled(ids) }
    moved.group_by { |transfer| transfer.current_ticket.ticket_listing.show.date_and_time }.each do |starts, group|
      notify(group, notified_starts_at: starts) { |ids| TicketTransferMailer.date_changed(ids) }
    end
  end

  # Stamped before the email is queued, so a rerun never sends twice.
  def notify(transfers, stamps)
    return if transfers.empty?

    ids = transfers.map(&:id)
    return unless TicketTransfer.where(id: ids, stopped_notice_at: nil).update_all(stamps.merge(updated_at: Time.current)).positive?

    yield(ids).deliver_later
  end

  # The holders' reminders, the morning the buyers' go out
  # (TicketRemindersJob): the same number of days before the show.
  def remind!(profile, today = Date.current)
    day = today + profile.reminder_days_before
    listings = TicketListing.where(organization_id: profile.organization_id).where.not(status: %w[draft canceled])
                            .joins(:show).where(shows: { canceled: false, date_and_time: day.all_day })
    held = Ticket.where(ticket_listing_id: listings.select(:id), status: "valid").where.not(ticket_transfer_id: nil)
    due = TicketTransfer.live.sent.where(id: held.select(:ticket_transfer_id), reminded_at: nil, stopped_notice_at: nil)
                        .where(sent_at: ...TicketRemindersJob::JUST_BOUGHT.ago).to_a
    due.group_by(&:token).each_value do |transfers|
      ids = transfers.map(&:id)
      next unless TicketTransfer.where(id: ids, reminded_at: nil).update_all(reminded_at: Time.current).positive?

      TicketTransferMailer.reminder(ids).deliver_later
    end
  end
end
