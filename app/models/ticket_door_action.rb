# frozen_string_literal: true

# One action a phone took while working the door with no connection, sent
# once its connection came back (TicketDoorActions applies them). client_id
# is the phone's own id for the action: it is unique for a date, so an
# action sent twice is applied once. acted_at is the phone's clock,
# received_at ours.
#
# outcome says what it came to. An action that did not add up keeps
# needs_look and a note until someone on the team marks it looked at
# (Ticketing, on the date's page); nothing is ever refused, because the
# person was already let in.
class TicketDoorAction < ApplicationRecord
  KINDS = %w[check_in undo deliver comp cash card].freeze
  # checked_in, unchecked, delivered, comped: done as the phone showed.
  # already: the ticket was already in, or the product already delivered.
  # not_valid: a refunded, moved, or unpaid ticket was let in.
  # unknown: a code that is no ticket, or a ticket or product we do not have.
  # wrong_date: a ticket for another date, or another organization.
  # nothing_to_undo: the check-in had already been taken back.
  # over_comp_limit, over_capacity: comps issued past the limit or the seats.
  # not_allowed: a comp or a sale from someone who is not box office.
  # error: a comp or a cash sale that could not be recorded.
  # sold: a cash sale, recorded and checked in.
  # paid: Scan to pay, paid on the buyer's phone and checked in.
  # not_paid: Scan to pay with no payment for it (yet: a payment that comes
  #   later turns it into paid, TicketDoorActions.paid!).
  OUTCOMES = %w[checked_in unchecked delivered comped sold paid already not_valid unknown wrong_date nothing_to_undo
                over_comp_limit over_capacity not_allowed not_paid error].freeze
  KIND_WORDS = { "check_in" => "Check-in", "undo" => "Uncheck", "deliver" => "Product delivered", "comp" => "Comps issued",
                 "cash" => "Cash sale", "card" => "Scan to pay" }.freeze
  OUTCOME_WORDS = {
    "checked_in" => "Checked in", "unchecked" => "Unchecked", "delivered" => "Delivered", "comped" => "Issued and checked in",
    "sold" => "Recorded and checked in", "paid" => "Paid and checked in", "not_paid" => "No payment",
    "already" => "Already done", "not_valid" => "Not a valid ticket", "unknown" => "Not found", "wrong_date" => "For another date",
    "nothing_to_undo" => "Nothing to uncheck", "over_comp_limit" => "Past the comp limit", "over_capacity" => "Past the seats left",
    "not_allowed" => "Not allowed", "error" => "Not recorded"
  }.freeze

  belongs_to :organization
  belongs_to :ticket_listing
  belongs_to :user, optional: true
  belongs_to :ticket, optional: true
  belongs_to :ticket_order, optional: true
  belongs_to :ticket_order_item, optional: true
  belongs_to :looked_by, class_name: "User", optional: true

  validates :client_id, presence: true, length: { maximum: 100 }, uniqueness: { scope: :ticket_listing_id }
  validates :kind, inclusion: { in: KINDS }
  validates :outcome, inclusion: { in: OUTCOMES }
  validates :acted_at, :received_at, presence: true

  scope :to_look_at, -> { where(needs_look: true, looked_at: nil) }
  scope :in_order, -> { order(:acted_at, :id) }

  def kind_words
    KIND_WORDS.fetch(kind, kind)
  end

  def outcome_words
    OUTCOME_WORDS.fetch(outcome, outcome)
  end

  def to_look_at?
    needs_look && looked_at.nil?
  end

  # What the phone is told about its action.
  def as_result
    { id: client_id, outcome: outcome, needs_look: needs_look, note: note }
  end
end
