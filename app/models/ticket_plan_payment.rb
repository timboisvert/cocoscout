# frozen_string_literal: true

# One charge of a TicketPaymentPlan: when it's due, what it's made of, what
# became of it, and what it made (a renewal's new membership, a month's
# gift). Three tries over 7 days when the card fails.
class TicketPlanPayment < ApplicationRecord
  STATUSES = %w[due paid failed refunded canceled].freeze
  MAX_TRIES = 3
  # Days after the try before it that the second and third tries wait.
  RETRY_AFTER = { 1 => 3, 2 => 4 }.freeze

  belongs_to :ticket_payment_plan, inverse_of: :payments
  belongs_to :organization
  belongs_to :made, polymorphic: true, optional: true

  validates :status, inclusion: { in: STATUSES }

  scope :open, -> { where(status: %w[due failed]) }

  def plan = ticket_payment_plan

  # Whether it's time to try (again).
  def try_now?(today = Date.current)
    return false unless status.in?(%w[due failed]) && due_on <= today
    return true if tries.zero?

    tries < MAX_TRIES && last_tried_at.to_date + RETRY_AFTER.fetch(tries) <= today
  end
end
