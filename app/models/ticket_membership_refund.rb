# frozen_string_literal: true

# Money given back on a membership, all or part (the 1.7 plan's "Fix on main
# first" item 5; Ticketing::MembershipRefunds). It records what the member
# got back and what that cost the organization's balance: a refund that
# gives back everything left ends the membership and gives back our 50¢, so
# the organization gives up that much less; a part refund keeps the
# membership, and our 50¢ stands.
class TicketMembershipRefund < ApplicationRecord
  STATUSES = %w[pending succeeded failed].freeze

  belongs_to :organization
  belongs_to :ticket_membership
  belongs_to :refunded_by, class_name: "User", optional: true

  validates :status, inclusion: { in: STATUSES }
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }

  scope :succeeded, -> { where(status: "succeeded") }
end
