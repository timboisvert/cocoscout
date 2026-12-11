# frozen_string_literal: true

# One line of "what this payee is being paid for" inside a payout run. Rolls up
# into a PayoutBatchItem (the payee's total = one Stripe transfer). See
# CreatePayoutContributions for the model's shape.
class PayoutContribution < ApplicationRecord
  belongs_to :payout_batch
  belongs_to :payout_batch_item
  belongs_to :payee, polymorphic: true
  belongs_to :source, polymorphic: true, optional: true
  # The run this line was first on, when a close-out moved it to the
  # "Waiting on bank info" run (PayoutRunCloseOut).
  belongs_to :moved_from_batch, class_name: "PayoutBatch", optional: true, inverse_of: :moved_out_contributions

  # Earning ledger entries a staff contribution posts (performer contributions
  # post none — their earning lives on the ShowPayoutLineItem). dependent:
  # :destroy so removing a contribution from an open run reverses what it owed.
  has_many :payout_ledger_entries, as: :source, dependent: :destroy
  # A Tips line carries the tip shares Pay People pulled onto it (Settle up).
  # When the line goes (taken out of a draft, the draft discarded, the day
  # reopened), its shares are simply not on a run any more: they wait on
  # Pay People again instead of blocking the delete.
  has_many :tip_shares, dependent: :nullify

  # Negative amounts are real: a contract service settled by payout deduction
  # is a negative line on the item, so the payee sees their gross share and
  # the deduction itemized (see ContractorPayoutRunService).
  validates :amount_cents, presence: true, numericality: { only_integer: true }
  validates :label, presence: true
  # What kind of money the line is — "staffing" (staff pay, paid as entered) or
  # "performer" (everything else, netted against the performer ledger). It
  # decides how the item settles and which ledger the payout debits.
  validates :category, inclusion: { in: PayoutLedgerEntry::CATEGORIES }

  # Contributions that count toward the payee's transfer and ledger. Excludes
  # recorded-only lines like cash tips, which are kept for the record but never
  # paid (staff already took their split from the bar tip jar).
  scope :payable, -> { where(excluded_from_payout: false) }

  # Course-derived sources are paid out of money CocoScout already holds
  # (students paid us over the enrollment period), not money the org funds from
  # its bank. See #held_funds?.
  HELD_SOURCE_TYPES = %w[CourseOfferingPayout CourseOfferingPayoutLineItem].freeze

  # True when this line is paid from money CocoScout already holds FOR the org,
  # so funding the run must not debit the org's bank for it: every course line
  # (instructors and the org's remainder), and any line remitting money to the
  # organization itself (collected contract payments). An OUTGOING contract
  # payment to a contractor is normal bank-funded money — its source is also a
  # ContractPayment, which is why direction is judged by payee, not source.
  # Another organization as the payee (a contract share paid into a
  # contractor's own organization's balance) is not held money: it's owed
  # like any payee's, and the run funds it.
  def held_funds?
    (payee_type == "Organization" && payee_id == payout_batch&.organization_id) || HELD_SOURCE_TYPES.include?(source_type)
  end

  # What kind of money this line is, for "what's in this run" on the run page.
  MONEY_KINDS = {
    staff: "Staff pay", stipend: "Stipends", show: "Show payouts", course: "Course payouts",
    contract: "Contract payments", advance: "Advances", balance: "Balance payouts"
  }.freeze

  def money_kind
    return :stipend if source_type == "StipendPayment"
    return :staff if category == "staffing"
    return :advance if source_type == "PersonAdvance"
    return :course if HELD_SOURCE_TYPES.include?(source_type)
    return :contract if source_type == "ContractPayment"
    return :balance if source_type.nil?

    :show
  end

  # A charge they owed (a rehearsal, a service) netted out of their share on
  # this run: a negative line whose source is the incoming contract payment.
  def deduction?
    amount_cents.negative? && source_type == "ContractPayment" && source&.direction_incoming?
  end

  # What a deduction was for, without the run's "(deducted)" suffix.
  def deduction_label
    source.respond_to?(:display_name) ? source.display_name : label.to_s.delete_suffix(" (deducted)")
  end

  # Shares with the deductions taken out of each, for a payee's own pages:
  # [[contribution, [deductions]]]. A deduction sits under the share from its
  # own contract on the same item, else the first line it can.
  def self.with_deductions(contributions)
    deductions, lines = contributions.partition(&:deduction?)
    taken = Hash.new { |h, k| h[k] = [] }
    deductions.each do |d|
      host = lines.find { |c| c.source_type == "ContractPayment" && c.source&.contract_id == d.source.contract_id } || lines.first
      host ? taken[host.id] << d : lines << d
    end
    lines.map { |c| [ c, taken[c.id] ] }
  end

  def worksheet_entries
    Array(worksheet)
  end

  # The work dates this line covers, as [oldest, newest] Dates — so a payee
  # sees "Tips · Jun 12 – Jul 3" instead of a bare "Tips". Tips/cash-tips use
  # their per-day worksheet; worked-hours lines use the time entries tied to
  # this run. Nil for undated lines (bonus, reimbursement, balance payouts).
  # hours_spans: { run id => [first, last started_at] } for this payee, when
  # the caller read them all at once.
  def covered_date_range(hours_spans: nil)
    worksheet_dates = worksheet_entries.filter_map do |w|
      Date.parse(w["date"].to_s)
    rescue Date::Error
      nil
    end
    return [ worksheet_dates.min, worksheet_dates.max ] if worksheet_dates.any?

    if label.to_s.start_with?("Worked hours") && payee_type == "Person"
      min, max = hours_spans ? hours_spans[payout_batch_id] : StaffTimeEntry.where(payout_batch_id: payout_batch_id, person_id: payee_id)
                                                                           .pluck(Arel.sql("MIN(started_at)"), Arel.sql("MAX(started_at)")).first
      return [ min.to_date, max.to_date ] if min && max
    end

    nil
  end

  # If a contribution goes away (e.g. its show payout is recalculated and the
  # source line is deleted), re-sum the payee's item — and drop the item if it
  # has nothing left — then re-total the run.
  after_destroy :resettle_item_and_batch

  # A charge netted out of a contract share is marked paid the moment its
  # negative line joins the run. If that line comes off an unpaid run (the
  # draft discarded), the charge goes back to owed — otherwise it reads as
  # settled, and the share re-added to a new run pays out gross.
  after_destroy :undo_contract_deduction
  # Contract money on a run is the run's to post; off it, it's owed on its own.
  after_commit :restate_contract_money, on: %i[create destroy]

  private

  def restate_contract_money
    return unless source_type == "ContractPayment"

    payment = ContractPayment.find_by(id: source_id)
    BooksOutsidePoster.post_contract_payment!(payment) if payment
  end

  def undo_contract_deduction
    return unless source_type == "ContractPayment" && amount_cents.negative?
    return if payout_batch_item&.paid?

    ContractPayment.find_by(id: source_id)&.undo_deduction!
  end

  def resettle_item_and_batch
    item = payout_batch_item
    # Never touch a paid item — the money already moved and its ledger payout is
    # history. Only open (unpaid) items resettle or drop.
    if item.nil? || item.paid?
      # leave the paid item and its ledger entry untouched
    elsif item.payout_contributions.payable.exists?
      # Staff lines settle as entered and performer lines net against the
      # ledger (PayoutBatchItem#settle_amount!). Legacy course runs are the
      # plain sum of their lines. Recorded-only lines (cash tips) never count.
      if payout_batch&.kind == "course"
        item.update_columns(amount_cents: item.payout_contributions.payable.sum(:amount_cents), updated_at: Time.current)
      else
        item.settle_amount!
      end
    elsif item.persisted?
      item.destroy
    end
    payout_batch.recalculate_total! if payout_batch&.persisted?
  end
end
