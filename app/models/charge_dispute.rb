# frozen_string_literal: true

# Where a disputed charge stands at Stripe: waiting for a response, with the
# bank, won, or lost. The money side is TicketDispute's (the amount and the
# fee leave the balance when the dispute opens, and the amount comes back if
# it's won; a bank's inquiry, the "warning" statuses, takes nothing);
# this is what the notices read, so "Respond in Stripe" is only said while a
# response is still needed (Tim, 2026-12-14). Kept current by Stripe's
# dispute events and by ChargeDisputeRefreshJob, which asks Stripe about
# every dispute that isn't closed.
class ChargeDispute < ApplicationRecord
  NEEDS_RESPONSE = %w[needs_response warning_needs_response].freeze
  UNDER_REVIEW = %w[under_review warning_under_review].freeze
  # "prevented" is a dispute Stripe resolved before it became a chargeback.
  CLOSED = %w[won lost warning_closed prevented].freeze
  # A bank's inquiry: not a dispute unless it becomes one.
  INQUIRY = %w[warning_needs_response warning_under_review warning_closed].freeze
  # Stripe doesn't have the disputed amount: it never took it, or gave it
  # back (keeping its fee, when it's won).
  NO_MONEY_TAKEN = (INQUIRY + %w[prevented won]).freeze

  belongs_to :organization
  belongs_to :source, polymorphic: true

  validates :stripe_dispute_id, :status, presence: true

  # A dispute takes back the sales rep's commission, and winning it restores it.
  after_commit -> { Sales::CommissionPoster.post_for!(source) }, on: %i[create update]

  scope :still_open, -> { where.not(status: CLOSED) }
  scope :open_inquiries, -> { still_open.where(status: INQUIRY) }

  def self.money_taken?(status) = NO_MONEY_TAKEN.exclude?(status.to_s)

  # What Stripe says about a dispute, kept on its row.
  def self.record!(source, dispute, again: true)
    return if dispute.id.blank?

    row = find_or_initialize_by(stripe_dispute_id: dispute.id)
    due = dispute.respond_to?(:evidence_details) ? dispute.evidence_details&.[](:due_by) : nil
    row.update!(organization: source.organization, source: source, status: dispute.status.to_s,
                reason: (dispute.reason if dispute.respond_to?(:reason)) || row.reason,
                amount_cents: (dispute.amount if dispute.respond_to?(:amount)) || row.amount_cents,
                evidence_due_by: due ? Time.zone.at(due.to_i) : row.evidence_due_by, checked_at: Time.current)
    row
  rescue ActiveRecord::RecordNotUnique
    # Two events for one new dispute at once: the second finds the first's row.
    again ? record!(source, dispute, again: false) : raise
  end

  # The latest dispute on something bought, or nil.
  def self.for(source)
    where(source: source).order(:id).last
  end

  # The purchases whose dispute still waits for a response: money is out of
  # the balance for them, and Stripe says a response is needed, or nothing
  # has heard from Stripe about them yet. `inquiries: true` is the bank
  # inquiries that wait for one instead, which have taken nothing.
  def self.waiting_sources(organization, inquiries: false)
    latest = where(organization_id: organization.id).order(:id).pluck(:source_type, :source_id, :status)
                                                  .to_h { |type, id, status| [ [ type, id ], status ] }
    return latest.select { |_, status| status == "warning_needs_response" }.keys if inquiries

    taken = OrgCashEntry.where(organization_id: organization.id, entry_type: "ticket_dispute").where(amount_cents: ...0)
                        .order(:id).pluck(:source_type, :source_id).uniq
    taken.select { |key| latest[key].nil? || latest[key] == "needs_response" }
  end

  def needs_response? = NEEDS_RESPONSE.include?(status)
  def under_review? = UNDER_REVIEW.include?(status)
  def lost? = status == "lost"
  def won? = status == "won"
  def closed? = CLOSED.include?(status)
  def open_inquiry? = INQUIRY.include?(status) && !closed?
  def money_taken? = self.class.money_taken?(status)
end
