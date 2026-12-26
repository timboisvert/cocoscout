# frozen_string_literal: true

# A donation: a gift to the organization, chosen by the person giving it,
# on its own line and never the price of getting in (a "donation" required
# for a ticket is a ticket). Given at checkout beside tickets, on the
# organization's donation page, or at the door by card or cash.
#
# By card it is one more line on the checkout's payment (TicketPurchase),
# as a membership or a pass is. It counts as one paid ticket (Tim,
# 2026-12-08): our 50¢, and the card processing at cost. Whoever gives can
# choose to cover both; what they pay is then the gift, whole. Cash at the
# door carries no fees, as a cash ticket carries none.
#
# amount_cents is the gift they chose; total_cents is what they pay (the
# same, or more when they cover the fees); org_net_cents reaches the
# organization's balance.
class TicketDonation < ApplicationRecord
  STATUSES = %w[pending paid refunded canceled].freeze
  # checkout: with an order, online. page: the donation page, no show.
  # door_card / door_tap / door_cash: at the door, as ticket orders are.
  CHANNELS = %w[checkout page door_card door_tap door_cash].freeze
  ROUNDINGS = %w[dollar cent].freeze
  MIN_CENTS = 100
  MAX_CENTS = 1_000_000
  PLATFORM_FEE_CENTS = TicketPricing::PLATFORM_FEE_CENTS

  Quote = Data.define(:total_cents, :platform_fee_cents, :processing_cents, :org_net_cents)

  belongs_to :organization
  belongs_to :ticket_purchase, optional: true, inverse_of: :ticket_donations
  belongs_to :ticket_order, optional: true
  belongs_to :ticket_listing, optional: true
  belongs_to :production, optional: true
  belongs_to :recorded_by, class_name: "User", optional: true

  normalizes :donor_email, with: ->(e) { e.to_s.strip.downcase.presence }

  validates :status, inclusion: { in: STATUSES }
  validates :channel, inclusion: { in: CHANNELS }
  validates :cover_rounding, inclusion: { in: ROUNDINGS }
  validates :amount_cents, numericality: { only_integer: true, greater_than_or_equal_to: MIN_CENTS, less_than_or_equal_to: MAX_CENTS }
  validates :donor_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_nil: true

  before_validation { self.token ||= SecureRandom.urlsafe_base64(24) }

  # Stripe's fee lands after the payment; CocoScout's own ledger takes it then.
  after_commit -> { CocoScoutLedgerPoster.post_for!(self) },
               if: -> { (saved_changes.keys & %w[stripe_fee_cents total_cents platform_fee_cents]).any? && !destroyed? }

  scope :given, -> { where(status: "paid") }
  scope :was_given, -> { where(status: %w[paid refunded]) }
  scope :newest, -> { order(paid_at: :desc, id: :desc) }

  def pending? = status == "pending"
  def paid? = status == "paid"
  def refunded? = status == "refunded"
  def cash? = channel == "door_cash"
  # Given, whether or not it was refunded since.
  def was_given? = status.in?(%w[paid refunded])
  def at_door? = channel.start_with?("door_")
  # A line on a payment, as an order is: nothing of it is a fee the donor
  # paid on top, since the whole of what they pay is the gift.
  def buyer_fee_cents = 0

  # What a gift costs and where each cent goes.
  #   covered     they chose to cover the fees, so the organization receives
  #               at least the gift: rounded up to the next whole dollar, or
  #               to the cent (the box office's setting, DonationSettings).
  #   alongside_cents  what the same card payment already carries (tickets):
  #               the processing's fixed part is paid once per charge, so a
  #               gift added to tickets costs less to process than one alone.
  #   in_person   tapped on the door phone.
  #   cash        counted at the door: no fees.
  def self.quote(amount_cents:, covered: false, rounding: "dollar", alongside_cents: 0, in_person: false, cash: false)
    amount = amount_cents.to_i
    return Quote.new(total_cents: amount, platform_fee_cents: 0, processing_cents: 0, org_net_cents: amount) if cash || amount.zero?

    cost = ->(total) { processing_on(total, alongside_cents, in_person: in_person) }
    total = amount
    if covered
      total += 1 while total - cost.call(total) - PLATFORM_FEE_CENTS < amount
      total = ((total + 99) / 100) * 100 if rounding == "dollar"
    end
    Quote.new(total_cents: total, platform_fee_cents: PLATFORM_FEE_CENTS, processing_cents: cost.call(total),
              org_net_cents: total - cost.call(total) - PLATFORM_FEE_CENTS)
  end

  # What a gift adds to the card processing of the charge it rides on.
  def self.processing_on(total_cents, alongside_cents, in_person: false)
    with = TicketPricing.processing_cents(alongside_cents.to_i + total_cents, in_person: in_person)
    alongside_cents.to_i.positive? ? with - TicketPricing.processing_cents(alongside_cents.to_i, in_person: in_person) : with
  end

  # Its numbers, from its gift and what else its payment carries.
  def price!(alongside_cents: 0)
    quote = self.class.quote(amount_cents: amount_cents, covered: fees_covered, rounding: cover_rounding,
                             alongside_cents: alongside_cents, in_person: channel == "door_tap", cash: cash?)
    update!(total_cents: quote.total_cents, platform_fee_cents: quote.platform_fee_cents,
            processing_cents: quote.processing_cents, org_net_cents: quote.org_net_cents)
    self
  end

  # Its line on an order: "Donation", or "Donation, fees covered".
  def summary_label = fees_covered? ? "Donation, fees covered" : "Donation"

  # "Carols in the Park", or the donation page.
  def for_words
    production&.name || ticket_listing&.display_title || "The donation page"
  end

  # Where it was given, in the Donations page's words.
  def how_words
    { "checkout" => "Online", "page" => "Online", "door_card" => "At the door, by card",
      "door_tap" => "At the door, by card", "door_cash" => "At the door, cash" }.fetch(channel)
  end

  def donor_words = donor_name.presence || donor_email.presence || "No name"

  # What a donor needs for their taxes, when donations to the organization
  # were tax-deductible as this one was given (NonprofitStatus words it for
  # the kind of nonprofit). Nil when the thank-you carries no tax sentence.
  def tax_sentence = (organization.nonprofit_status.receipt_sentence if tax_receipt?)
end
