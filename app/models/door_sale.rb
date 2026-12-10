# frozen_string_literal: true

# What the door phone is taking a card for (Tim, 2026-12-08): an order,
# with or without a donation on it, or a donation by itself (a checkout
# with no order). The door's "Scan to pay" and Tap to Pay pages show either
# the same way, found by the order's token or the donation checkout's.
class DoorSale
  class NotFound < ActiveRecord::RecordNotFound; end

  attr_reader :listing, :order, :purchase

  def self.find!(listing, token)
    order = listing.ticket_orders.where(channel: TicketOrder::DOOR_CARD_CHANNELS).find_by(token: token.to_s)
    return new(listing, order: order) if order

    purchase = TicketPurchase.joins(:ticket_donations)
                             .where(ticket_donations: { ticket_listing_id: listing.id, channel: TicketOrder::DOOR_CARD_CHANNELS })
                             .find_by(token: token.to_s)
    raise NotFound, "No door sale with that token" unless purchase

    new(listing, purchase: purchase)
  end

  def initialize(listing, order: nil, purchase: nil)
    @listing = listing
    @order = order
    @purchase = purchase || order&.ticket_purchase
  end

  # A donation by itself: nobody is getting a ticket.
  def alone? = order.nil?
  def token = alone? ? purchase.token : order.token

  # The donation in the sale, however it stands (never a canceled one).
  def donation
    return @donation if defined?(@donation)

    @donation = purchase&.ticket_donations&.where&.not(status: "canceled")&.first
  end

  # An amount is chosen and "cover the fees?" is still to be answered.
  def fees_open? = donation.present? && donation.pending? && donation.fees_asked?

  def paid? = alone? ? purchase.paid? : order.paid?

  def over?
    return purchase.status != "pending" || purchase.hold_expired? if alone?

    order.status != "pending" || order.hold_expired?
  end

  def expires_at = alone? ? purchase.expires_at : order.expires_at

  # What the card pays: the tickets, and the donation with them.
  def total_cents
    donation && purchase ? purchase.card_cents : order.total_cents
  end

  # "2 × General, a $20.00 donation", or "A $20.00 donation".
  def lines_words
    money = ActiveSupport::NumberHelper.number_to_currency(donation.total_cents / 100.0) if donation
    return "A #{money} donation" if alone?

    tickets = order.tickets.includes(:ticket_tier).group_by(&:ticket_tier).map { |tier, rows| "#{rows.size} × #{tier.name}" }
    (tickets + [ ("a #{money} donation" if donation) ]).compact.join(", ")
  end

  # They changed their mind: the seats go back, and a donation with them.
  def cancel!
    if donation && purchase&.pending?
      purchase.expire!
    elsif order&.pending?
      order.update!(status: "expired", expires_at: Time.current)
    end
  end
end
