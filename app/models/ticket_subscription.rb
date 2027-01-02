# frozen_string_literal: true

# A subscriber (advanced ticketing §2a): one person's standing in a
# subscription pass, the seats they keep on every date, and their renewal.
# Their page is /tickets/my-subscription/<token>.
class TicketSubscription < ApplicationRecord
  # The patron this belongs to (Patrons, the 1.7 plan's §3).
  include PatronSource

  STATUSES = %w[pending active renewal_open renewed released canceled].freeze
  STATUS_LABELS = { "pending" => "Not paid", "active" => "Subscribed", "renewal_open" => "Renewal open", "renewed" => "Renewed",
                    "released" => "Not renewed", "canceled" => "Canceled" }.freeze

  belongs_to :organization
  belongs_to :ticket_pass
  belongs_to :ticket_purchase, optional: true
  belongs_to :follower, optional: true
  belongs_to :renewed_from, class_name: "TicketSubscription", optional: true
  belongs_to :renewal_pass, class_name: "TicketPass", optional: true
  # The series they hold seats in, and the one their renewal is held in. A
  # "They choose" subscriber has neither: their credits (the holding) pay
  # for a date and seats picked for each production.
  belongs_to :series, class_name: "TicketPassSeries", foreign_key: :ticket_pass_series_id, optional: true, inverse_of: :subscriptions
  belongs_to :renewal_series, class_name: "TicketPassSeries", optional: true
  belongs_to :ticket_pass_holding, optional: true
  has_many :seat_holds, class_name: "TicketSeatHold", dependent: :nullify

  validates :status, inclusion: { in: STATUSES }
  validates :quantity, numericality: { only_integer: true, greater_than: 0 }

  before_validation { self.token ||= SecureRandom.urlsafe_base64(24) }

  scope :active, -> { where(status: %w[active renewal_open]) }

  def to_param = token
  def status_label = STATUS_LABELS.fetch(status)
  def first_name = buyer_name.to_s.split.first.presence || "there"

  def seats = Seat.where(id: seat_ids).includes(seat_section: :seat_chart).sort_by { |s| [ s.seat_section_id, s.row_label, s.number ] }
  def seat_labels = seats.map(&:full_label)

  # The orders this subscription's purchase made, one per date.
  def orders = ticket_purchase ? ticket_purchase.ticket_orders.includes(ticket_listing: :show).to_a : []

  # They pick a date and seats for each production.
  def chooses_dates? = ticket_pass_holding_id.present?

  # Waiting for the box office to answer a request for other seats.
  def seat_request_open? = seat_requested_at.present? && seat_request_answered_at.nil?

  def renewable?(at = Time.current)
    status == "renewal_open" && renewal_pass && renewal_pass.status.in?(%w[draft on_sale]) && (renewal_pass.renewal_closes_at.nil? || renewal_pass.renewal_closes_at > at)
  end
end
