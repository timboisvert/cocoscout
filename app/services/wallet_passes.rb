# frozen_string_literal: true

# Tickets in Apple Wallet and Google Wallet (1.7 plan §5). A pass carries the
# ticket's own QR code, so working the door is the same whichever the buyer
# shows. Each wallet is there only when its keys are (WalletPasses::Apple,
# WalletPasses::Google): with none, no button is drawn and nothing is sent.
#
# Keeping a pass true: refunds, voids, moves, seat changes, check-ins, and a
# date's own changes write tickets with update_all, so no callback fires.
# Every service that does it calls changed! with the tickets it touched
# (spec/services/wallet_passes_changed_spec.rb lists them and fails on one
# that doesn't).
module WalletPasses
  # Apple takes at most this many passes in one bundle.
  BUNDLE_LIMIT = 10
  # changed! is often called inside the transaction that changes the
  # tickets; the jobs read the tickets a moment later, once it has committed.
  JOB_WAIT = 5.seconds

  module_function

  def apple? = Apple.configured?

  def google? = Google.configured?

  def any? = apple? || google?

  # A key or an id: from the environment, else Rails credentials (wallet:).
  def setting(name)
    ENV[name].presence || Rails.application.credentials.dig(:wallet, name.downcase.to_sym)
  end

  # The ticket's pass, made the first time it is added to a wallet.
  def for(ticket)
    WalletPass.live.find_by(ticket_id: ticket.id) || WalletPass.create!(ticket: ticket)
  rescue ActiveRecord::RecordNotUnique
    WalletPass.live.find_by!(ticket_id: ticket.id)
  end

  # The ticket went to someone else (TicketTransfers): the pass in the first
  # holder's wallet goes inactive, with the code it had and a line saying
  # where the ticket went. The new holder adds a pass of their own.
  def retire!(ticket, code:, words:)
    WalletPass.live.where(ticket_id: ticket.id).update_all(retired_at: Time.current, retired_code: code, retired_words: words.to_s.first(250))
    changed!(ticket)
  end

  # The tickets of an order that can be added: the ones that are still good.
  def tickets_of(order)
    return [] unless order.paid?

    # A ticket transferred to someone else is theirs to add, from their own page.
    order.tickets.select { |ticket| Ticket::SOLD_STATUSES.include?(ticket.status) && !ticket.transferred? }.sort_by(&:id)
  end

  # These tickets changed (tickets, ids, or a relation): the phones holding
  # them are sent for the new pass. Tickets nobody added to a wallet cost one
  # query and nothing else. Never raises: a wallet is never why a refund or a
  # check-in fails.
  def changed!(tickets)
    scope = tickets.is_a?(ActiveRecord::Relation) ? tickets.select(:id) : Array(tickets).map { |ticket| ticket.respond_to?(:id) ? ticket.id : ticket }
    pass_ids = WalletPass.where(ticket_id: scope).pluck(:id)
    return if pass_ids.empty?

    WalletPass.where(id: pass_ids).update_all(changed_at: Time.current, updated_at: Time.current)
    pass_ids.each_slice(200) do |ids|
      WalletPassApplePushJob.set(wait: JOB_WAIT).perform_later(ids) if apple?
      WalletPassGoogleUpdateJob.set(wait: JOB_WAIT).perform_later(ids) if google?
    end
  rescue StandardError => e
    Rails.logger.error("WalletPasses.changed! #{e.class}: #{e.message}")
    Rails.error.report(e, handled: true)
    nil
  end

  # A date moved, changed rooms, or was canceled or brought back: every
  # ticket for it, and what Google shows for the date itself.
  def show_changed!(show, notice: nil)
    listing_ids = TicketListing.where(show_id: show.id).pluck(:id)
    return if listing_ids.empty?

    changed!(Ticket.where(ticket_listing_id: listing_ids))
    return unless google? && WalletPass.in_google.joins(:ticket).where(tickets: { ticket_listing_id: listing_ids }).exists?

    listing_ids.each { |id| WalletPassGoogleClassJob.set(wait: JOB_WAIT).perform_later(id, notice&.to_s) }
  rescue StandardError => e
    Rails.logger.error("WalletPasses.show_changed! #{e.class}: #{e.message}")
    Rails.error.report(e, handled: true)
    nil
  end
end
