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
# A donation that came another way (1.6, Nonprofits) is recorded by hand:
# a check, cash, a bank transfer, a grant, or goods and services. No card
# is charged and there are no fees. Goods and services carry a description
# and, when the organization knows it, a value for its own books; the
# receipt and the year-end letter never state that value.
#
# amount_cents is the gift they chose; total_cents is what they pay (the
# same, or more when they cover the fees); org_net_cents reaches the
# organization's balance.
class TicketDonation < ApplicationRecord
  # The patron this belongs to (Patrons, the 1.7 plan's §3).
  include PatronSource

  STATUSES = %w[pending paid refunded canceled].freeze
  # checkout: with an order, online. page: the donation page, no show.
  # door_card / door_tap / door_cash: at the door, as ticket orders are.
  # Recorded by hand, in the order the Record a donation window offers them.
  RECORDED = {
    "check" => "A check", "cash" => "Cash", "bank" => "A bank transfer", "grant" => "A grant", "in_kind" => "Goods or services"
  }.freeze
  CHANNELS = (%w[checkout page door_card door_tap door_cash] + RECORDED.keys).freeze
  ROUNDINGS = %w[dollar cent].freeze
  MIN_CENTS = 100
  MAX_CENTS = 1_000_000
  RECORDED_MAX_CENTS = 100_000_000_00
  PLATFORM_FEE_CENTS = TicketPricing::PLATFORM_FEE_CENTS

  Quote = Data.define(:total_cents, :platform_fee_cents, :processing_cents, :org_net_cents)

  belongs_to :organization
  belongs_to :ticket_purchase, optional: true, inverse_of: :ticket_donations
  belongs_to :ticket_order, optional: true
  belongs_to :ticket_listing, optional: true
  belongs_to :production, optional: true
  belongs_to :recorded_by, class_name: "User", optional: true
  # The campaign it was given to, and the fund its money is kept in (the
  # campaign's, or one chosen when it was recorded). No fund is General.
  belongs_to :donation_campaign, optional: true
  belongs_to :fund, optional: true

  normalizes :donor_email, with: ->(e) { e.to_s.strip.downcase.presence }

  validates :status, inclusion: { in: STATUSES }
  validates :channel, inclusion: { in: CHANNELS }
  validates :cover_rounding, inclusion: { in: ROUNDINGS }
  validates :amount_cents, numericality: { only_integer: true, greater_than_or_equal_to: MIN_CENTS, less_than_or_equal_to: MAX_CENTS }, unless: :recorded?
  # A grant or a check can be larger than a card donation, and goods and
  # services can have no stated value at all.
  validates :amount_cents, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: RECORDED_MAX_CENTS }, if: :recorded?
  validates :amount_cents, numericality: { greater_than: 0, message: "is needed" }, if: -> { recorded? && !in_kind? }
  validates :description, presence: { message: "says what was given" }, if: :in_kind?
  validates :description, length: { maximum: 140 }
  validates :check_number, length: { maximum: 30 }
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
  def recorded? = RECORDED.key?(channel)
  def in_kind? = channel == "in_kind"
  def grant? = channel == "grant"
  # No card and no fees: cash counted while working the door, or recorded by hand.
  def no_fees? = cash? || recorded?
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
                             alongside_cents: alongside_cents, in_person: channel == "door_tap", cash: no_fees?)
    update!(total_cents: quote.total_cents, platform_fee_cents: quote.platform_fee_cents,
            processing_cents: quote.processing_cents, org_net_cents: quote.org_net_cents)
    self
  end

  # Its line on an order: "Donation", or "Donation, fees covered".
  def summary_label = fees_covered? ? "Donation, fees covered" : "Donation"

  # "Carols in the Park", or the donation page.
  def for_words
    production&.name || ticket_listing&.display_title || donation_campaign&.name || fund&.name ||
      (recorded? ? "Recorded by hand" : "The donation page")
  end

  # Where it was given, in the Donations page's words.
  def how_words
    return recorded_words if recorded?

    { "checkout" => "Online", "page" => "Online", "door_card" => "While working the door, by card",
      "door_tap" => "While working the door, by card", "door_cash" => "While working the door, cash" }.fetch(channel)
  end

  # "Recorded: a check, number 2291", "Recorded: a grant, by check 10482".
  def recorded_words
    words = RECORDED.fetch(channel).sub(/\A./, &:downcase)
    number = check_number.presence
    words += channel == "check" ? ", number #{number}" : ", by check #{number}" if number
    "Recorded: #{words}"
  end

  # Where and how, on a campaign's own list: "At checkout, The Snow Queen",
  # "On its page", "While working the door, cash".
  def campaign_how_words
    case channel
    when "checkout" then [ "At checkout", production&.name || ticket_listing&.display_title ].compact.join(", ")
    when "page" then "On its page"
    else how_words
    end
  end

  # What it adds to a donor's year: nothing for goods and services, whose
  # value is the donor's to state, never ours.
  def letter_cents = in_kind? ? 0 : total_cents

  def donor_words = donor_name.presence || donor_email.presence || "No name given"

  # What a donor needs for their taxes, when donations to the organization
  # were tax-deductible as this one was given (NonprofitStatus words it for
  # the kind of nonprofit). Nil when the thank-you carries no tax sentence.
  #
  # A donor who received a thank-you (DonationThanks, 1.7) is told what it
  # was worth and what's left to deduct, in place of "nothing was received".
  def tax_sentence
    return nil unless tax_receipt?
    return organization.nonprofit_status.receipt_sentence unless thank_you_value_cents.positive?

    status = organization.nonprofit_status.status_sentence
    status && "#{status} #{DonationThanks.receipt_words(amount_cents, thank_you_words.presence || 'a gift certificate', thank_you_value_cents)}"
  end
end
