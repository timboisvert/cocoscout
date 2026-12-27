# frozen_string_literal: true

# The Donation box on a checkout (Tim, 2026-12-08): where the request
# stands, for the page and for Pay. Nothing is ever chosen for the person:
# an amount, then (when the organization lets people cover the fees) one of
# two buttons, or "No donation today".
#
# On a ticket checkout whose tickets cost $0.00 one choice comes before the
# button works, so the request is seen; with a price the box is an extra. A
# donation by itself (the donation page, or the door with no ticket) is a
# checkout with no order: DonationCheckout.for_purchase.
class DonationCheckout
  attr_reader :order, :purchase, :settings, :donation

  def self.for_purchase(purchase) = new(nil, purchase: purchase)

  def initialize(order, purchase: nil)
    @order = order
    @purchase = purchase || order.ticket_purchase
    @donation = @purchase&.ticket_donations&.find_by(status: "pending")
    listing = order&.ticket_listing || @donation&.ticket_listing
    @settings = listing ? DonationSettings.for(listing) : DonationSettings.for_organization(organization)
  end

  def organization = purchase&.organization || order.organization

  # A donation by itself: no tickets with it.
  def alone? = order.nil?

  def channel = order&.channel || donation&.channel
  def at_door? = channel.to_s.start_with?("door_")

  # The box shows: donations are requested here (at checkout, at the door,
  # or on the donation page).
  def offered?
    return false unless purchase
    return settings.at_door? if at_door?

    # A campaign's own page takes donations whether or not the
    # organization's donation page is switched on.
    alone? ? (settings.page? || (settings.enabled? && donation&.donation_campaign_id.present?)) : settings.at_checkout?
  end

  # The campaign this donation goes to (1.6): the one already on it, or the
  # one requested in this place right now. The box names it, so nobody
  # gives to a campaign's fund without reading its name.
  def campaign
    return donation.donation_campaign if donation
    return if alone?

    DonationCampaign.requested(organization, at_door? ? :at_door : :at_checkout)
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
  def must_choose? = !alone? && offered? && tickets_cents.zero?

  # The two fee buttons' numbers for the amount chosen.
  def choices
    settings.choices(donation.amount_cents, alongside_cents: alongside_cents, in_person: channel == "door_tap")
  end

  # What still has to be chosen before paying, in the page's words; nil when nothing.
  def waiting_words
    return nil unless offered?
    return "Choose one of the two donation buttons above." if state == :fees
    return %(Choose a donation amount or "No donation today" above.) if state == :choose && must_choose?

    nil
  end
end
