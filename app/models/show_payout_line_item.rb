# frozen_string_literal: true

class ShowPayoutLineItem < ApplicationRecord
  belongs_to :show_payout
  belongs_to :payee, polymorphic: true, optional: true  # Person or Group (optional for guests)
  belongs_to :manually_paid_by, class_name: "User", optional: true
  # Removed (Tim, 2026-11-30: "people who are never gonna put their info in...
  # stars and garters should be able to just choose to take that back"): the
  # organization decided this line won't be paid. The line stays, at nothing
  # owed and settled, so it leaves every "to pay" list and a recalculation
  # keeps it; removed_amount is what it was, for putting it back.
  belongs_to :removed_by, class_name: "User", optional: true

  has_one :show, through: :show_payout
  has_one :production, through: :show_payout

  # A correction (Tim, 2026-11-04): the day was reopened after this person
  # was paid, and the show now pays them a different amount. The paid line
  # stays exactly as it was paid; the difference is a line of its own for
  # the same person, pointing back at it. More owed is a positive line that
  # rides the next run like any other. Overpaid is a negative line: it never
  # rides a run, and its negative earning on the payee ledger is what takes
  # the money out of their next pay.
  belongs_to :correction_of, class_name: "ShowPayoutLineItem", optional: true
  has_many :corrections, class_name: "ShowPayoutLineItem", foreign_key: :correction_of_id, dependent: :destroy, inverse_of: :correction_of

  has_many :advance_recoveries, dependent: :destroy
  has_many :person_advances, through: :advance_recoveries

  # Ledger entries this line item sourced (its earning, and a payout when paid).
  # dependent: :destroy so a recalculation (line_items.destroy_all) can't orphan
  # ledger entries and inflate a balance.
  has_many :payout_ledger_entries, as: :source, dependent: :destroy

  # This line's slot in a payout run, if it's been added to one. dependent:
  # :destroy so recalculating a show (which deletes line items) detaches it from
  # the run and re-totals it (see PayoutContribution#resettle_item_and_batch).
  has_one :payout_contribution, as: :source, dependent: :destroy

  # Payee types that carry a company-wide payout balance (guests do not).
  LEDGER_PAYEE_TYPES = %w[Person Contractor Group].freeze

  # Payment methods for tracking how payments were made. "stripe" is the internal
  # marker for a line paid through a payout run and "n/a" for $0 lines — both are
  # stored, never hand-picked. MANUAL_PAYMENT_METHODS is what a manager can choose
  # when recording an offline payment.
  PAYMENT_METHODS = %w[cash check zelle venmo other historical n/a stripe removed].freeze
  MANUAL_PAYMENT_METHODS = %w[cash check zelle venmo other historical].freeze

  # Payout statuses for tracking payment state
  PAYOUT_STATUSES = %w[pending success failed].freeze

  validates :amount, presence: true
  validates :amount, numericality: { greater_than_or_equal_to: 0 }, unless: :correction?
  # Allow same person to have multiple line items if one is an individual
  # allocation; a correction sits beside the line it corrects.
  validates :payee_id, uniqueness: { scope: [ :show_payout_id, :payee_type, :is_individual_allocation ], conditions: -> { where(correction_of_id: nil) } },
                       if: -> { payee_id.present? && !correction? }
  validates :payment_method, inclusion: { in: PAYMENT_METHODS }, allow_nil: true
  validates :payout_status, inclusion: { in: PAYOUT_STATUSES }, allow_nil: true

  # The manager's choice for this line on the day's Settle up page (Tim,
  # 2026-11-04): on the payout run when the day settles, or held back for
  # now. A line paid another way is manually_paid, whatever its choice.
  PAY_CHOICES = %w[run hold].freeze
  validates :pay_choice, inclusion: { in: PAY_CHOICES }

  def held? = pay_choice == "hold"
  def correction? = correction_of_id.present?
  # Overpaid: a negative correction, taken out of their next pay by the ledger.
  def overpaid? = correction? && amount.to_d.negative?
  # Paid as Tim means it (2026-11-04): paid another way, sent, or on a
  # payout run that has been submitted. Only a draft run can still change.
  def paid_or_submitted?
    return true if paid?

    batch = payout_contribution&.payout_batch
    batch.present? && !batch.open?
  end
  # Who this line pays, for matching a line across a recalculation.
  def pay_choice_key = [ payee_type, payee_id, guest_name, is_individual_allocation ]

  # Rides the run when its day settles: chosen to, unpaid, not on one yet.
  def rides_on_settle? = pay_choice == "run" && !paid? && !in_payout_run? && amount.to_f.positive?
  # Guests must have a name
  validates :guest_name, presence: true, if: :is_guest?
  # Non-guests must have a payee
  validates :payee, presence: true, unless: :is_guest?

  after_save :check_all_paid, if: -> { saved_change_to_manually_paid? || saved_change_to_payout_status? }

  scope :by_amount, -> { order(amount: :desc) }
  scope :by_name, -> { includes(:payee).sort_by { |li| li.payee.name } }
  scope :already_paid, -> { where(manually_paid: true) }
  scope :not_already_paid, -> { where(manually_paid: false, payout_reference_id: nil) }
  # The canonical paid/unpaid split (mirrors #paid?): manually marked paid OR
  # transferred via a Stripe payout run. The `already_paid`/`not_already_paid`
  # scopes above only see the manual case, so use these for money/people tallies.
  scope :paid, -> { where("manually_paid OR (payout_reference_id IS NOT NULL AND payout_status = 'success')") }
  scope :unpaid, -> { where("NOT manually_paid AND (payout_reference_id IS NULL OR payout_status IS DISTINCT FROM 'success')") }
  scope :individual_allocations, -> { where(is_individual_allocation: true) }
  scope :guests, -> { where(is_guest: true) }

  scope :not_removed, -> { where(removed_at: nil) }

  def removed? = removed_at.present?

  # Can the organization decide not to pay this line? Not once it's paid, and
  # not a correction or a line an advance was taken out of.
  def removable?
    !paid? && !correction? && amount.to_d.positive? && advance_deduction.to_d.zero?
  end

  # Nothing is owed on this line any more. Its earning comes off the payee's
  # ledger (and so the books); taking it off a payout run is the caller's
  # (PayoutRunRelease), after this, so the run settles to the new balance.
  def remove!(by_user)
    return false unless removable?

    now = Time.current
    transaction do
      update!(removed_at: now, removed_by: by_user, removed_amount: amount, amount: 0,
              manually_paid: true, manually_paid_at: now, manually_paid_by: by_user,
              payment_method: "removed", paid_at: now)
      sync_earning_ledger_entry!
      sync_payout_ledger_entry!
      show_payout.recalculate_total!
    end
    true
  end

  # Owed again, at what it was.
  def restore!
    return false unless removed?

    transaction do
      show_payout.revert_to_awaiting_payout! if show_payout.paid?
      update!(amount: removed_amount, removed_at: nil, removed_by: nil, removed_amount: nil,
              manually_paid: false, manually_paid_at: nil, manually_paid_by: nil,
              payment_method: nil, payment_notes: nil, paid_at: nil)
      sync_earning_ledger_entry!
      sync_payout_ledger_entry!
      show_payout.recalculate_total!
    end
    true
  end

  def mark_as_already_paid!(by_user, method: nil, notes: nil, paid_on: nil)
    paid_time = paid_on.present? ? (Date.parse(paid_on.to_s).noon rescue Time.current) : Time.current
    update!(
      manually_paid: true,
      manually_paid_at: Time.current,
      manually_paid_by: by_user,
      payment_method: method,
      payment_notes: notes,
      paid_at: paid_time
    )
    sync_payout_ledger_entry!
  end

  def mark_as_offline_paid!(by_user, method:, notes: nil)
    update!(
      manually_paid: true,
      manually_paid_at: Time.current,
      manually_paid_by: by_user,
      payment_method: method,
      payment_notes: notes,
      paid_at: Time.current
    )
    sync_payout_ledger_entry!
  end

  # Marked paid because its payout run's item was transferred via Stripe. Only
  # flips this line's display/traceability state — the run's PayoutBatchItem
  # posts the ledger payout, so we deliberately don't post another one here.
  def mark_paid_via_payout_run!(reference_id: nil)
    update!(
      payout_status: "success",
      payout_reference_id: reference_id,
      payment_method: "stripe",
      paid_at: Time.current
    )
  end

  # The run that paid this came back — see PayoutBatchItem#mark_returned!. Back
  # to awaiting payout so it's owed again and can join the next run. A line
  # marked paid by hand isn't touched: that money really did change hands.
  def mark_unpaid_via_payout_run!
    return if manually_paid?
    return unless payout_status == "success"

    update!(payout_status: nil, payout_reference_id: nil, paid_at: nil, payment_method: nil)
    sync_payout_ledger_entry!
  end

  def unmark_as_already_paid!
    return restore! if removed?

    # If payout was marked as paid, revert it to awaiting_payout
    if show_payout.paid?
      show_payout.revert_to_awaiting_payout!
    end

    update!(
      manually_paid: false,
      manually_paid_at: nil,
      manually_paid_by: nil,
      payment_method: nil,
      payment_notes: nil,
      paid_at: nil,
      payout_reference_id: nil,
      payout_status: nil,
      payout_error: nil
    )
    sync_payout_ledger_entry!
  end

  # Whether this line item participates in the company-wide payout ledger.
  def ledger_eligible?
    !is_guest? && payee_id.present? && LEDGER_PAYEE_TYPES.include?(payee_type)
  end

  # A bank-connected performer: they're paid through a Stripe payout run, not
  # hand-paid per show via Venmo/Zelle. Legacy performers (Venmo/Zelle/cash) are
  # unaffected. False until the payee connects a bank, so the existing per-show
  # pay flow is unchanged for everyone today. (Historically called "auto-pay",
  # but adding to a run is a manual step — see #in_payout_run?.)
  def auto_payout?
    return false if is_guest? || paid?
    return false unless payee.respond_to?(:can_receive_payouts?) && payee.can_receive_payouts?

    # Still awaiting a run — not yet covered by a completed payout.
    !settled_via_payout_run?
  end

  # Whether this line has actually been added to a payout run yet. Bank-connected
  # performers show a badge, but nothing moves until a manager clicks
  # "Add to payout run", so the badge must distinguish "ready to add" from "added".
  def in_payout_run?
    payout_contribution.present?
  end

  # Staged in an OPEN or in-flight run — the money is queued to move (or moving)
  # and needs no further action. A contribution on a failed/canceled batch
  # doesn't count: that money fell back to needing attention.
  def staged_in_open_run?
    batch = payout_contribution&.payout_batch
    batch.present? && PayoutBatchService::UNSETTLED_BATCH_STATUSES.include?(batch.status)
  end

  # A bank-connected performer whose balance has already been paid down by a
  # completed payout run. Their per-show line reads "Paid · payout run" instead
  # of forever showing "Auto-pay · next payout run".
  def settled_via_payout_run?
    return false if is_guest? || paid?
    return false unless ledger_eligible? && payee.respond_to?(:can_receive_payouts?) && payee.can_receive_payouts?

    org = show_payout&.production&.organization
    return false unless org

    org.payout_balance_cents_for(payee) <= 0 && paid_via_batch?(org)
  end

  # Post/refresh this line item's `earning` entry (net of advances) on the ledger.
  # Idempotent per line item. No-op for guests and non-ledger payees.
  def sync_earning_ledger_entry!
    return unless ledger_eligible?

    org = show_payout&.production&.organization
    return unless org
    # A removed line earns nothing: no row, not a row of zero.
    return PayoutLedgerEntry.unpost!(source: self, entry_type: "earning") if removed?

    PayoutLedgerEntry.post!(
      organization: org,
      payee: payee,
      entry_type: "earning",
      amount_cents: (net_amount.to_d * 100).round,
      source: self,
      description: "Show payout earning",
      occurred_at: show&.date_and_time || show_payout&.calculated_at || Time.current
    )
  end

  # Post a `payout` entry when this line item is paid (manually/offline), or
  # remove it when unpaid. Keeps the ledger balance in step with the paid state.
  # A line paid through a payout run posts nothing of its own: the run's item
  # posted the payout (see #mark_paid_via_payout_run!), and a second entry
  # here would take the same money out of the payee's balance twice. That
  # used to happen whenever a show's earnings were synced again after one of
  # its lines had gone out on a run.
  def sync_payout_ledger_entry!
    return unless ledger_eligible?

    org = show_payout&.production&.organization
    return unless org

    if paid? && !removed? && (manually_paid? || payout_contribution.nil?)
      PayoutLedgerEntry.post!(
        organization: org,
        payee: payee,
        entry_type: "payout",
        amount_cents: -(net_amount.to_d * 100).round,
        source: self,
        description: payment_method_label ? "Paid via #{payment_method_label}" : "Paid",
        occurred_at: paid_at || Time.current
      )
    else
      PayoutLedgerEntry.unpost!(source: self, entry_type: "payout")
    end
  end

  def paid?
    manually_paid? || (payout_reference_id.present? && payout_status == "success")
  end

  def payout_pending?
    payout_status == "pending"
  end

  def payout_failed?
    payout_status == "failed"
  end

  def paid_offline?
    manually_paid? && payment_method.present?
  end

  def payment_method_label
    return nil unless payment_method
    case payment_method
    when "cash" then "Cash"
    when "check" then "Check"
    when "zelle" then "Zelle"
    when "venmo" then "Venmo"
    when "historical" then "Historical"
    when "n/a" then "N/A"
    when "other" then "Other"
    when "removed" then "Removed"
    when "stripe" then "CocoScout" # paid through a payout run — provider isn't user-facing
    else payment_method.titleize
    end
  end

  # Net amount after advance deductions
  def net_amount
    amount - (advance_deduction || 0)
  end

  # Calculation details accessors
  def calculation_breakdown
    calculation_details["breakdown"] || []
  end

  def calculation_formula
    calculation_details["formula"] || ""
  end

  # Human-readable explanation of how amount was calculated
  def calculation_explanation
    return "Manual entry" if calculation_details.blank?

    formula = calculation_formula
    return formula if formula.present?

    # Build from breakdown
    breakdown = calculation_breakdown
    return "No calculation recorded" if breakdown.empty?

    breakdown.join(" → ")
  end

  # Payee display name
  def payee_name
    is_guest? ? guest_name : (payee&.name || "Unknown")
  end

  private

  # Has a completed payout batch actually sent this payee money for this org?
  def paid_via_batch?(org)
    PayoutBatchItem.paid
                   .joins(:payout_batch)
                   .where(payout_batches: { organization_id: org.id })
                   .where(payee_type: payee.class.polymorphic_name, payee_id: payee_id)
                   .exists?
  end

  # Check if all line items are paid and auto-mark the show payout as paid
  def check_all_paid
    return unless paid? # Only check when marking as paid, not when unmarking

    # Reload show_payout to get fresh line_items count
    payout = show_payout.reload
    return if payout.paid? # Already paid

    # Check if all line items are now paid (an overpaid correction is never
    # paid: it comes out of later pay)
    if payout.line_items.all? { |line| line.paid? || line.overpaid? }
      # Directly update to paid status (skip the approval requirement for manual payments)
      payout.update!(status: "paid")
    end
  end
end
