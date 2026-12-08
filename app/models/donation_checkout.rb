# frozen_string_literal: true

# The Donation box on a ticket checkout (Tim, 2026-12-08): where the
# request stands for one order, for the page and for Pay. Nothing is ever
# chosen for the person: an amount, then (when the organization lets people
# cover the fees) one of two buttons, or "No donation today".
#
# On an order whose tickets cost $0.00 one choice comes before the button
# works, so the request is seen. On an order with a price the box is an extra.
class DonationCheckout
  attr_reader :order, :purchase, :settings, :donation

  def initialize(order)
    @order = order
    @purchase = order.ticket_purchase
    @settings = DonationSettings.for(order.ticket_listing)
    @donation = purchase&.ticket_donations&.find_by(status: "pending")
  end

  def at_door? = order.channel.to_s.start_with?("door_")

  # The box shows: donations are requested here, at checkout or at the door.
  def offered?
    purchase.present? && (at_door? ? settings.at_door? : settings.at_checkout?)
  end

  # :choose (nothing yet), :fees (an amount, the fee question open),
  # :given (ready to pay), :declined ("No donation today").
  def state
    return donation.fees_asked? ? :fees : :given if donation

    purchase&.donation_declined? ? :declined : :choose
  end

  # What the order costs without the donation.
  def tickets_cents = purchase.total_cents - donation&.total_cents.to_i

  # What the card carries beside the donation (TicketPurchase#price!).
  def alongside_cents = [ tickets_cents - purchase.gift_certificate_cents.to_i, 0 ].max

  # Tickets at $0.00: an amount or "No donation today" before the button works.
  def must_choose? = offered? && tickets_cents.zero?

  # The two fee buttons' numbers for the amount chosen.
  def choices
    settings.choices(donation.amount_cents, alongside_cents: alongside_cents, in_person: order.channel == "door_tap")
  end

  # What still has to be chosen before paying, in the page's words; nil when nothing.
  def waiting_words
    return nil unless offered?
    return "Choose one of the two donation buttons above." if state == :fees
    return %(Choose a donation amount or "No donation today" above.) if state == :choose && must_choose?

    nil
  end
end
