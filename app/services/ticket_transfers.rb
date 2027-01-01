# frozen_string_literal: true

# Transferring tickets (1.7 plan §6): a buyer transfers one of their tickets
# to someone else, a manager does it for them, or the tickets are sent as a
# gift at checkout. One mechanism:
#
#   - the ticket gets a new code, and the one it had stops working. The old
#     code is kept on the TicketTransfer, so the scanner says where the
#     ticket went instead of "no ticket with that code";
#   - the ticket's holder is the person who received it (holder_name,
#     holder_email), who becomes a patron marked as having received a ticket,
#     and never a follower;
#   - the order, the money, and any refund stay with the buyer;
#   - a pass in the buyer's wallet goes inactive (WalletPasses.retire!);
#   - whoever received it is emailed the ticket, with a page of their own.
#
# Whoever received a ticket can't transfer it again, and the buyer can't
# take it back. A manager can (take_back!): the ticket gets the code it had
# before, so the buyer's first email works again.
module TicketTransfers
  class Error < StandardError; end

  NOTE_LIMIT = 500

  module_function

  # Why this ticket can't be transferred right now, in words for whoever is
  # trying; nil when it can. by_manager: a manager isn't held to the
  # organization's switch or the cutoff.
  def refusal(ticket, by_manager: false, at: Time.current)
    order = ticket.ticket_order
    listing = ticket.ticket_listing
    show = listing.show
    return "This ticket isn't paid for yet." unless order.paid?
    return "This show was canceled." if show.canceled || listing.status == "canceled"
    return "This ticket was already transferred to #{ticket.holder_name}." if ticket.transferred?
    return "This ticket is checked in, so it can't be transferred." if ticket.checked_in?
    return "This ticket is no longer valid." unless ticket.status == "valid"
    return "This show already started." if at >= show.date_and_time
    return nil if by_manager

    rules = TransferRules.for(listing)
    return "#{listing.organization.name} doesn't offer transferring this ticket. Reply to your confirmation email and they can help." unless rules.offered_for?(ticket)
    unless rules.open?(show, at: at)
      return "Tickets for this show could be transferred until #{rules.until_at(show).strftime('%-l:%M %p on %A, %B %-d')}. Reply to your confirmation email and #{listing.organization.name} can help."
    end

    nil
  end

  # The tickets on an order its buyer can transfer now.
  def offered(order, at: Time.current)
    order.tickets.select { |ticket| refusal(ticket, at: at).nil? }
  end

  # One ticket to someone else. by: the manager doing it for the buyer.
  # token, kind, send_at, hide_price: a gift's (gift!). deliver: false when
  # the caller emails everything at once.
  def transfer!(ticket, name:, email:, note: nil, by: nil, kind: "transfer", token: nil, send_at: nil, hide_price: false, deliver: true)
    name = name.to_s.squish
    email = email.to_s.strip.downcase
    raise Error, "Add their name." if name.blank?
    raise Error, "Check their email address." unless email.match?(URI::MailTo::EMAIL_REGEXP)

    transfer = nil
    old_code = nil
    Ticket.transaction do
      ticket = Ticket.lock.find(ticket.id)
      if (why = refusal(ticket, by_manager: by.present? || kind == "gift"))
        raise Error, why
      end

      order = ticket.ticket_order
      organization = order.organization
      old_code = ticket.code
      patron = Patrons.attach!(organization, email: email, name: name, origin: "received")
      transfer = TicketTransfer.create!(organization: organization, ticket: ticket, ticket_order: order, patron: patron, transferred_by: by,
                                        token: token || TicketTransfer.new_token, kind: kind,
                                        from_name: ticket.holder_name.presence || order.buyer_name, from_email: order.buyer_email,
                                        to_name: name, to_email: email, note: note.to_s.strip.first(NOTE_LIMIT).presence,
                                        old_code: old_code, new_code: Ticket.new_code, hide_price: hide_price, send_at: send_at,
                                        notified_starts_at: ticket.ticket_listing.show.date_and_time)
      ticket.update_columns(code: transfer.new_code, holder_name: name, holder_email: email, ticket_transfer_id: transfer.id, updated_at: Time.current)
    end

    WalletPasses.retire!(ticket, code: old_code, words: "This ticket was transferred to #{name}.")
    Webhooks.safely("ticket.transferred") do
      Webhooks.publish(transfer.organization, "ticket.transferred") do
        { ticket: Api::Presenters.ticket(transfer.ticket.reload), transferred_to: { name: transfer.to_name, email: transfer.to_email },
          transferred_from: { name: transfer.from_name, email: transfer.from_email }, gift: transfer.gift? }
      end
    end
    TicketTransferDeliveryJob.perform_later(transfer.token) if deliver && (send_at.nil? || send_at <= Time.current)
    transfer
  end

  # A manager takes a transferred ticket back for the buyer. The ticket gets
  # the code it had before (a new one where it has since moved to another
  # date), the code the other person had stops working, and both are
  # emailed. Refused once the ticket is checked in.
  def take_back!(transfer, by:)
    ticket = nil
    dead_code = nil
    Ticket.transaction do
      transfer = TicketTransfer.lock.find(transfer.id)
      raise Error, "This transfer was already taken back." unless transfer.live?

      ticket = transfer.current_ticket
      raise Error, "This ticket is no longer valid, so there is nothing to take back." unless ticket
      ticket = Ticket.lock.find(ticket.id)
      raise Error, "#{transfer.to_name} is checked in with this ticket. Uncheck it first." if ticket.checked_in?

      dead_code = ticket.code
      same = ticket.id == transfer.ticket_id && !Ticket.exists?(code: transfer.old_code)
      code = same ? transfer.old_code : Ticket.new_code
      name = transfer.from_name == transfer.ticket_order.buyer_name ? nil : transfer.from_name
      # The code the other person held goes on the list the scanner reads.
      transfer.update!(taken_back_at: Time.current, taken_back_by: by, new_code: dead_code)
      ticket.update_columns(code: code, holder_name: name, holder_email: nil, ticket_transfer_id: nil, updated_at: Time.current)
    end

    # The other person's pass goes inactive; the buyer's works again.
    WalletPasses.retire!(ticket, code: dead_code, words: "This ticket went back to #{transfer.from_name.presence || 'the person who purchased it'}.")
    WalletPass.where(ticket_id: ticket.id, retired_code: ticket.code).where.not(retired_at: nil).order(:id).limit(1)
              .update_all(retired_at: nil, retired_code: nil, retired_words: nil, changed_at: Time.current, updated_at: Time.current)
    WalletPasses.changed!(ticket)
    if transfer.sent_at
      TicketTransferMailer.stopped([ transfer.id ], "taken_back").deliver_later
      transfer.update_columns(stopped_notice_at: Time.current)
    end
    TicketTransferMailer.returned(transfer.id).deliver_later if transfer.from_email.present?
    transfer
  end

  # Is "Send these tickets as a gift" offered at this checkout? Never at
  # the door, and only while the date's tickets can still be transferred.
  def gift_offered?(order, at: Time.current)
    return false if order.channel.to_s.start_with?("door") || order.channel == "comp"
    # Several shows purchased at once (a pass's, a cart's) aren't one gift.
    return false if order.ticket_purchase && order.ticket_purchase.ticket_orders.count > 1

    listing = order.ticket_listing
    rules = TransferRules.for(listing)
    rules.gifts? && rules.open?(listing.show, at: at)
  end

  # What the buyer entered under "Send these tickets as a gift", checked and
  # kept on the order until it is paid. Unchecked: cleared.
  def save_gift!(order, raw)
    unless raw.present? && raw[:on] == "1" && gift_offered?(order)
      order.update!(gift_name: nil, gift_email: nil, gift_message: nil, gift_send_at: nil, gift_hide_price: false) if order.gift_email.present?
      return
    end

    name = raw[:name].to_s.squish
    email = raw[:email].to_s.strip.downcase
    raise Error, "Add the name of the person these tickets are for." if name.blank?
    raise Error, "Check the email address of the person these tickets are for." unless email.match?(URI::MailTo::EMAIL_REGEXP)

    send_at = nil
    if raw[:when] == "later"
      send_at = begin
        Time.zone.parse(raw[:at].to_s)
      rescue ArgumentError
        nil
      end
      raise Error, "Choose the day and time to send the tickets." unless send_at
      raise Error, "Choose a time before the show starts to send the tickets." if send_at >= order.ticket_listing.show.date_and_time

      send_at = nil if send_at <= Time.current
    end
    order.update!(gift_name: name, gift_email: email, gift_message: raw[:message].to_s.strip.first(NOTE_LIMIT).presence,
                  gift_send_at: send_at, gift_hide_price: raw[:hide_price] == "1")
  end

  # A paid order that was a gift: every ticket is transferred at purchase,
  # to one page, and emailed at once or on the day the buyer chose. Runs
  # once: tickets already transferred are skipped.
  def gift!(order)
    return [] if order.gift_email.blank? || !order.paid?

    token = TicketTransfer.where(ticket_order_id: order.id, kind: "gift").live.pick(:token) || TicketTransfer.new_token
    made = order.tickets.where(status: "valid", ticket_transfer_id: nil).order(:id).filter_map do |ticket|
      transfer!(ticket, name: order.gift_name, email: order.gift_email, note: order.gift_message, kind: "gift", token: token,
                        send_at: order.gift_send_at, hide_price: order.gift_hide_price, deliver: false)
    rescue Error => e
      Rails.logger.error("[TicketTransfers] gift for order #{order.id}, ticket #{ticket.id}: #{e.message}")
      nil
    end
    TicketTransferDeliveryJob.perform_later(token) if made.any? && (order.gift_send_at.nil? || order.gift_send_at <= Time.current)
    made
  end

  # Was this order sent as a gift? (Its buyer gets a receipt, and the
  # tickets go to the other person.)
  def gift?(order) = order.gift_email.present?

  # Emails whoever received the tickets under this token, once. A gift
  # whose tickets stopped working before its day to arrive is never sent.
  def deliver!(token)
    transfers = TicketTransfer.live.where(token: token, sent_at: nil).includes(held_tickets: { ticket_listing: :show }).to_a
    return if transfers.empty?
    return unless TicketTransfer.where(id: transfers.map(&:id), sent_at: nil).update_all(sent_at: Time.current, updated_at: Time.current).positive?

    good = transfers.select { |transfer| (ticket = transfer.current_ticket) && !ticket.ticket_listing.show.canceled }
    (transfers - good).each { |transfer| transfer.update_columns(stopped_notice_at: Time.current) }
    TicketTransferMailer.received(good.map(&:id)).deliver_later if good.any?
  end

  # Where a code that is no ticket's went: the live transfer whose old code
  # it is (the buyer's copy), or the transfer taken back whose holder's code
  # it was. nil when the code was never a transferred ticket's.
  def trace(code)
    return nil if code.blank?

    TicketTransfer.live.where(old_code: code).order(:id).last || TicketTransfer.where(new_code: code).where.not(taken_back_at: nil).order(:id).last
  end

  # What the scanner says for a code found by trace: the first line, the
  # sentence, who holds the ticket that works, and the line for Last scans.
  def scan_words(transfer)
    ticket = transfer.live? ? transfer.current_ticket : Ticket.find_by(id: transfer.ticket_id)
    about = ticket && [ ticket.type_label, transfer.ticket_order.code ].compact.join(" · ")
    if transfer.live?
      { title: "Not this copy", message: "This ticket was transferred to #{transfer.to_name} on #{transfer.day_words}.",
        detail: [ "#{transfer.to_name} has the ticket that works.", about ].compact.join(" "),
        scan: [ transfer.from_name.presence, "Transferred to #{transfer.to_name}" ].compact.join(" · ") }
    else
      buyer = transfer.from_name.presence || "the buyer"
      { title: "Not this copy", message: "This ticket went back to #{buyer} on #{transfer.taken_back_at.strftime('%B %-d')}.",
        detail: [ "#{buyer.upcase_first} has the ticket that works.", about ].compact.join(" "),
        scan: [ transfer.to_name, "Went back to #{buyer}" ].join(" · ") }
    end
  end
end
