# frozen_string_literal: true

# One purchase: a buyer's tickets for one listing, and every cent of it —
# face value, discount, tax, our fee, card processing, what the buyer paid and
# what the theater keeps (see TicketPricing). Door cash sales and comps are
# orders too, so the door count and the books see everything.
#
# A pending online order holds its seats until expires_at; paying it turns its
# reserved tickets valid. money_path says where the money went: through
# CocoScout, through another site (Eventbrite, later), cash at the door, or
# nowhere (comps).
class TicketOrder < ApplicationRecord
  # The patron this belongs to (Patrons, the 1.7 plan's §3).
  include PatronSource

  STATUSES = %w[pending paid expired canceled refunded partially_refunded exchanged].freeze
  # Orders that were paid for, whatever happened since: refunded, or every
  # ticket moved to another date (the money went with them; see
  # TicketOrderExchange).
  WAS_PAID = %w[paid partially_refunded refunded exchanged].freeze
  # door_card: sold at the door, paid on the buyer's own phone (a QR on the
  # door phone opens checkout for them).
  # door_tap: sold at the door, the buyer's card tapped on the door phone
  # (Tap to Pay, TapToPay): an in-person charge, at Stripe's in-person rate.
  # pass / door_pass: a credit from a punch card or season pass, used online
  # or at the door (TicketPassCredits): nothing charged then.
  # group: a block paid on a group invoice (TicketGroupBooking); the money is
  # the invoice's, so the order's money_path is external.
  # elsewhere: sold and paid for outside CocoScout (another register or box
  # office) and recorded through the API, with money_path "external".
  CHANNELS = %w[online embed api door_cash door_card door_tap comp pass door_pass group elsewhere].freeze
  # Paid standing at the door, by card: they're checked in the moment it's paid.
  DOOR_CARD_CHANNELS = %w[door_card door_tap].freeze
  MONEY_PATHS = %w[cocoscout external cash none].freeze
  # Seats stay reserved this long while a buyer pays.
  HOLD = 10.minutes
  # Short, unambiguous order codes for people to read out at the door.
  CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789".chars.freeze

  belongs_to :organization
  belongs_to :ticket_listing
  # The checkout this order was paid in, with any other shows bought with it.
  belongs_to :ticket_purchase, optional: true, inverse_of: :ticket_orders
  belongs_to :ticket_discount_code, optional: true
  belongs_to :ticket_membership, optional: true
  # A gift certificate that paid gift_certificate_cents of this order (its
  # checkout's, shared onto each show's order); the card paid the rest.
  belongs_to :ticket_gift_certificate, optional: true
  # The short link (cocoscout.com/t/CODE) that brought the buyer, if one did.
  belongs_to :short_link, optional: true
  belongs_to :user, optional: true
  # Sold through the API (ApiKey), when it was.
  belongs_to :api_key, optional: true
  # Who gave a comp from the show page.
  belongs_to :issued_by, class_name: "User", optional: true
  # The order these tickets were moved from (TicketOrderExchange).
  belongs_to :exchanged_from, class_name: "TicketOrder", optional: true

  has_one :access_request, class_name: "TicketOrderAccessRequest", dependent: :destroy
  has_many :tickets, dependent: :destroy
  has_many :ticket_transfers, dependent: :destroy
  has_many :ticket_order_items, dependent: :destroy
  has_many :ticket_refunds, dependent: :delete_all
  # A donation given with this order (TicketDonation): its own line, its own money.
  has_many :ticket_donations, dependent: :nullify
  # Upgrades to a pricier ticket type that wait on a card payment.
  has_many :ticket_upgrades, dependent: :destroy
  has_many :exchanges_out, class_name: "TicketExchange", foreign_key: :from_order_id, inverse_of: :from_order, dependent: :restrict_with_exception
  has_one :exchange_in, class_name: "TicketExchange", foreign_key: :to_order_id, inverse_of: :to_order, dependent: :restrict_with_exception

  normalizes :buyer_email, with: ->(e) { e.to_s.strip.downcase.presence }

  # Stripe's fee lands an hour or so after the sale; CocoScout's own ledger
  # takes it then.
  after_commit -> { CocoScoutLedgerPoster.post_for!(self) },
               if: -> { (saved_changes.keys & %w[stripe_fee_cents total_cents platform_fee_cents]).any? }

  validates :status, inclusion: { in: STATUSES }
  validates :channel, inclusion: { in: CHANNELS }
  validates :money_path, inclusion: { in: MONEY_PATHS }
  validates :fee_mode, inclusion: { in: TicketingProfile::FEE_MODES }
  validates :code, :token, presence: true, uniqueness: true
  validates :buyer_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_nil: true

  before_validation :assign_code_and_token, on: :create
  before_validation :remember_what_buyer_was_told, on: :create

  scope :paid_like, -> { where(status: %w[paid partially_refunded]) }
  scope :was_paid, -> { where(status: WAS_PAID) }
  scope :holding, ->(at = Time.current) { where(status: "pending").where("ticket_orders.expires_at > ?", at) }
  scope :stale, ->(at = Time.current) { where(status: "pending").where("ticket_orders.expires_at <= ?", at) }

  def pending?
    status == "pending"
  end

  def paid?
    %w[paid partially_refunded].include?(status)
  end

  # The payment behind this order. Tickets moved to another date ride the
  # original order's payment, so refunds go back through it.
  def payment_intent_id
    stripe_payment_intent_id || ticket_purchase&.stripe_payment_intent_id || exchanged_from&.payment_intent_id
  end

  # The refund policy this order was sold under (or the date's today, for an
  # order from before policies), in buyers' words; nil for a comp or a free
  # order, which have nothing to refund.
  def refund_policy_words
    return nil if money_path == "none" || total_cents.to_i.zero?

    buyer_refund_policy.words
  end

  # The policy this order was bought under (its snapshot), else today's.
  def buyer_refund_policy
    RefundPolicy.from_snapshot(refund_policy) || RefundPolicy.for(ticket_listing)
  end

  # False under "All sales are final": the confirmation never tells a buyer
  # how to request a refund the policy just said there isn't (Tim, 2026-11-30).
  def refund_requests?
    buyer_refund_policy.kind != "none"
  end

  def hold_expired?(at = Time.current)
    pending? && expires_at.present? && expires_at <= at
  end

  # What the card paid (or will): the total less what a gift certificate covers.
  def card_cents
    total_cents - gift_certificate_cents
  end

  # Nothing a date has to be kept for: a comp whose tickets were all given
  # back, or a checkout nobody paid for. An order that took money (even if
  # since refunded: the books and the Stripe check point at it) or a ticket
  # still good keeps the date: it's canceled instead, so buyers are refunded.
  def disposable?
    if money_path == "none"
      return tickets.none? { |t| t.status.in?(Ticket::SOLD_STATUSES) } &&
             ticket_order_items.none? { |i| i.status.in?(TicketOrderItem::SOLD_STATUSES) }
    end

    (status.in?(%w[expired canceled]) || hold_expired?) && paid_at.nil?
  end

  # Before an abandoned checkout is deleted with its date: a PaymentIntent it
  # reached is canceled at Stripe, so a late payment can't land on an order
  # that's gone. Returns false (and says why) when one went through after all.
  def release_payment_intents!
    ids = [ stripe_payment_intent_id, ticket_purchase&.stripe_payment_intent_id ].compact_blank.uniq
    ids.each do |id|
      intent = Stripe::PaymentIntent.retrieve(id)
      next if intent.status == "canceled"

      if intent.status.in?(%w[succeeded processing requires_capture])
        errors.add(:base, "A payment for order #{code} went through. Refresh and cancel the show instead, so it's refunded.")
        return false
      end
      Stripe::PaymentIntent.cancel(id)
    end
    true
  end

  def to_param
    token
  end

  # The show as it stood when this order was made: the date, time and place
  # its buyer was told (see TicketShowChange).
  def told_current_show!
    show = ticket_listing.show
    assign_attributes(told_starts_at: show.date_and_time, told_location_id: show.location_id,
                      told_location_space_id: show.location_space_id)
  end

  private

  def remember_what_buyer_was_told
    told_current_show! if ticket_listing&.show && told_starts_at.nil?
  end

  def assign_code_and_token
    self.token ||= SecureRandom.urlsafe_base64(24)
    return if code.present?

    loop do
      self.code = Array.new(6) { CODE_ALPHABET.sample(random: SecureRandom) }.join
      break unless self.class.exists?(code: code)
    end
  end
end
