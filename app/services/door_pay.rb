# frozen_string_literal: true

# Scan to pay with no connection (Tim, 2026-12-11). With no connection the
# phone working the door can't start a checkout, so it makes the pay link
# itself (door_controller.js): what is being sold, a code it picks for the
# order, and a signature made with this date's key, which the saved guest
# list gives box office only (TicketDoorGuestList). The buyer scans it on
# their own phone, which has a connection, and the link starts the same
# checkout Scan to pay starts with a connection (door_card, at the door),
# with that code as the order's code. Paying checks them in
# (TicketOrderSettlement), and their phone shows Paid with the code, which
# the door matches to the code on its own screen.
#
# The link: /door/:listing_id/pay?r=CODE&q=TIER.COUNT-TIER.COUNT&p=PRODUCT.COUNT&d=CENTS&s=SIGNATURE
# r is a new order code (TicketOrder::CODE_ALPHABET), q the ticket types,
# p the products, d a donation in cents, and s the signature of them all.
class DoorPay
  class Invalid < StandardError; end

  SIGNATURE_LENGTH = 32
  # TicketOrder::CODE_ALPHABET written out, so the pattern is fixed.
  CODE = /\A[A-HJKMNP-Z2-9]{6}\z/
  # The link works until the phone's saved guest list is dropped
  # (TicketDoorGuestList's forget_at).
  OPEN_AFTER_CLOSE = 12.hours

  # This date's key: only box office's saved guest list carries it.
  def self.key(listing)
    OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, "door-pay:#{listing.id}")
  end

  # What is signed. door_controller.js (signPay) joins the same five.
  def self.payload(listing_id, params)
    [ listing_id, params[:r], params[:q], params[:p], params[:d] ].map(&:to_s).join("|")
  end

  def self.signature(listing, params)
    OpenSSL::HMAC.hexdigest("SHA256", key(listing), payload(listing.id, params)).first(SIGNATURE_LENGTH)
  end

  attr_reader :listing, :code

  def initialize(listing, params)
    @listing = listing
    @params = params
    @code = params[:r].to_s
  end

  def signed?
    given = @params[:s].to_s
    given.length == SIGNATURE_LENGTH && CODE.match?(code) && ActiveSupport::SecurityUtils.secure_compare(given, self.class.signature(listing, @params))
  end

  # The night is still on: not canceled, and not long over.
  def current?
    return false if listing.status == "canceled" || listing.show.canceled

    Time.current < DoorTonight.window(listing.show, listing.organization.ticketing_profile).end + OPEN_AFTER_CLOSE
  end

  def quantities = counts(@params[:q])
  def products = counts(@params[:p])
  def donation_cents = @params[:d].to_i.clamp(0, TicketDonation::MAX_CENTS)

  # The order for this code: the one already started (scanned again, or paid
  # already), or a new checkout. A try that ran out of time gives its code
  # up, so the same link starts again.
  def order!(client_ip: nil)
    existing = listing.ticket_orders.find_by(code: code)
    if existing
      raise Invalid, "This code has already been used. Ask the box office for a new one." unless existing.channel == "door_card"
      return existing if existing.paid? || (existing.pending? && !existing.hold_expired?)

      existing.update_columns(code: fresh_code, updated_at: Time.current)
    elsif TicketOrder.exists?(code: code)
      raise Invalid, "This code has already been used. Ask the box office for a new one."
    end
    raise Invalid, "This code has nothing on it to pay for. Ask the box office for a new one." if quantities.values.sum.zero?

    TicketOrder.transaction do
      order = TicketCheckout.start!(listing: listing, quantities: quantities, channel: "door_card", at_door: true, client_ip: client_ip)
      order.update!(code: code)
      TicketCheckout.set_items!(order, products) if products.values.any?(&:positive?)
      # They answer "cover the fees?" on their own phone, at checkout.
      Ticketing::Donations.set!(order, amount_cents: donation_cents) if donation_cents.positive?
      order
    end
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    # Scanned twice at once: the other one started it.
    listing.ticket_orders.find_by(code: code) || raise
  end

  private

  # "12.2-13.1" → { "12" => 2, "13" => 1 }
  def counts(value)
    value.to_s.split("-").first(30).filter_map do |pair|
      id, count = pair.split(".", 2)
      [ id, count.to_i.clamp(0, 50) ] if id.to_s.match?(/\A\d+\z/) && count.to_i.positive?
    end.to_h
  end

  def fresh_code
    loop do
      candidate = Array.new(6) { TicketOrder::CODE_ALPHABET.sample(random: SecureRandom) }.join
      return candidate unless TicketOrder.exists?(code: candidate)
    end
  end
end
