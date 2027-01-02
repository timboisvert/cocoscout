# frozen_string_literal: true

# What a buyer agreed to pay on their saved card (the 1.7 plan's §7): a
# membership that renews each term, a membership paid monthly, a season,
# pass, or course paid over time, or a monthly gift. Each charge is a
# TicketPlanPayment. Nothing is ever owed: a plan that stops just stops.
class TicketPaymentPlan < ApplicationRecord
  # season_card: a subscriber's card kept to renew next season with one
  # button (Ticketing::SeasonCards). It has no payments and never charges.
  KINDS = %w[membership_renewal membership_monthly over_time course_over_time donation_monthly season_card].freeze
  # pending: chosen at a checkout that isn't paid yet.
  STATUSES = %w[pending active paid_off stopped ended_unpaid].freeze

  belongs_to :organization
  belongs_to :patron, optional: true
  belongs_to :subject, polymorphic: true, optional: true
  has_many :payments, -> { order(:position, :id) }, class_name: "TicketPlanPayment", dependent: :destroy, inverse_of: :ticket_payment_plan

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }

  before_validation { self.token ||= SecureRandom.urlsafe_base64(24) }

  scope :active, -> { where(status: "active") }

  def self.for_membership(membership)
    where(subject: membership, kind: %w[membership_renewal membership_monthly])
  end

  def active? = status == "active"
  def monthly? = kind == "membership_monthly"
  # A season or a multi-show pass paid over time (Ticketing::SeatPayments).
  def over_time? = kind == "over_time"

  # The payment that comes next.
  def next_payment
    payments.select { |payment| payment.status.in?(%w[due failed]) }.min_by(&:due_on)
  end

  # "the Visa ending 4242"
  def card_words
    Ticketing::SavedCards.words(patron)
  end
end
