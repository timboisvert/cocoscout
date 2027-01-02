# frozen_string_literal: true

# One person's membership (advanced ticketing §2b): their level, when it
# runs, and its money (like a credit pass holding). Its page is
# /tickets/my-membership/<token>; the holder's email is their identity
# (an emailed code, Ticketing::BuyerVerification).
class TicketMembership < ApplicationRecord
  # The patron this belongs to (Patrons, the 1.7 plan's §3).
  include PatronSource

  STATUSES = %w[pending active expired canceled renewed].freeze
  STATUS_LABELS = { "pending" => "Not paid", "active" => "Active", "expired" => "Expired", "canceled" => "Canceled", "renewed" => "Renewed" }.freeze
  RENEW_BEFORE = 45.days
  RENEW_AFTER = 90.days

  belongs_to :organization
  belongs_to :level, class_name: "TicketMembershipLevel", foreign_key: :ticket_membership_level_id, inverse_of: :memberships
  belongs_to :ticket_purchase, optional: true
  belongs_to :follower, optional: true
  belongs_to :renewed_from, class_name: "TicketMembership", optional: true
  has_many :ticket_orders, dependent: :nullify
  has_many :refunds, class_name: "TicketMembershipRefund", dependent: :restrict_with_exception

  validates :status, inclusion: { in: STATUSES }
  validates :holder_email, format: { with: URI::MailTo::EMAIL_REGEXP }, allow_blank: true

  before_validation { self.token ||= SecureRandom.urlsafe_base64(24) }
  # A member keeps the perks they joined with until their membership ends
  # (Tim, 2026-12-09); a renewal is a new membership, with the level's perks
  # as they are that day.
  before_create { self.perks = level.perks_now if perks.blank? }

  scope :active, -> { where(status: "active") }
  scope :live, ->(on = Date.current) { active.where("ends_on >= ?", on) }

  def to_param = token
  def status_label = STATUS_LABELS.fetch(status)
  def first_name = holder_name.to_s.split.first.presence || "there"

  def usable?(on = Date.current)
    status == "active" && on.between?(starts_on, ends_on)
  end

  # Renewal opens 45 days before the end and stays open 90 days after.
  def renewable?(on = Date.current)
    return false unless status.in?(%w[active expired]) && level.status == "on_sale"

    on >= ends_on - RENEW_BEFORE && on <= ends_on + RENEW_AFTER
  end

  def days_left(on = Date.current) = (ends_on - on).to_i

  # Refund (Ticketing::MembershipRefunds): what's been given back, and what's
  # left to give, on one paid by card.
  def refunded_cents = refunds.succeeded.sum(:amount_cents)
  def refundable_cents = paid_by_card? ? [ total_cents - refunded_cents, 0 ].max : 0
  def paid_by_card? = paid_at.present? && total_cents.positive? && ticket_purchase&.stripe_payment_intent_id.present?

  # Sales tax (Ticketing::MembershipTax): what was added on top of the
  # price, and what the price already held.
  def added_tax_cents = tax_lines.sum { |line| line["included"] ? 0 : line["tax_cents"].to_i }
  def included_tax_cents = tax_cents - added_tax_cents

  # Their own copy of a perk (the level's, for a membership made before copies were kept).
  def perk(name) = perks.key?(name.to_s) ? perks[name.to_s] : level.public_send(name)
  def perk_words = TicketMembershipLevel.perk_words(perks.presence || level.perks_now)

  # Perks, asked by the checkout, the seat picker and the exchange flow.
  def discount_percent = usable? ? perk(:discount_percent).to_i : 0
  def presale? = usable? && perk(:presale_days).to_i.positive?
  def better_seats? = usable? && perk(:better_seats) == true
  def section_upgrade? = usable? && perk(:section_upgrade) == true
  def free_exchanges? = usable? && perk(:free_exchanges) == true
end
