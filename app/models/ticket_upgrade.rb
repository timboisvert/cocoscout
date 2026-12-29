# frozen_string_literal: true

# An upgrade to a pricier ticket type that waits on a card payment: the
# buyer has an invoice for the difference, and TicketUpgrades changes the
# tickets when it is paid.
#
#   waiting   the invoice is out
#   done      paid, and the tickets changed (ticket_exchange)
#   stuck     paid, but the tickets could not change (problem says why: the
#             seats went while the invoice was out); a manager tries again
#   canceled  taken back before it was paid
class TicketUpgrade < ApplicationRecord
  STATUSES = %w[waiting done stuck canceled].freeze

  belongs_to :organization
  belongs_to :ticket_order
  belongs_to :to_listing, class_name: "TicketListing"
  belongs_to :invoice, optional: true
  belongs_to :ticket_exchange, optional: true
  belongs_to :created_by, class_name: "User", optional: true

  validates :status, inclusion: { in: STATUSES }

  scope :waiting, -> { where(status: "waiting") }
  # Still to be dealt with: waiting on the payment, or paid and stuck.
  scope :open, -> { where(status: %w[waiting stuck]) }

  def waiting? = status == "waiting"
  def stuck? = status == "stuck"
  def tiers = chosen_tiers.to_h.transform_keys(&:to_i)
end
