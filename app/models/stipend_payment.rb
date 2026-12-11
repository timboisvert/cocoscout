# frozen_string_literal: true

# One stipend payment: the pay day, the time it covers, its amount and its
# report. On its pay day (and, where approval applies, once its report is
# approved) it joins the organization's open payout run as a staff line
# (StipendRun); "paid" means that run was submitted, as for all pay.
#
# kind "overpaid" is money paid ahead past a stipend's end: a negative line
# that comes off the person's next pay on a run.
class StipendPayment < ApplicationRecord
  KINDS = %w[pay overpaid].freeze
  STATUSES = %w[upcoming skipped paid_offline].freeze

  belongs_to :stipend, inverse_of: :payments
  belongs_to :organization
  belongs_to :person
  belongs_to :approved_by, class_name: "User", optional: true
  belongs_to :settled_by, class_name: "User", optional: true
  has_one :payout_contribution, as: :source, dependent: :destroy

  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }
  validates :pay_on, :period_starts_on, :period_ends_on, presence: true
  validates :amount_cents, numericality: { only_integer: true }

  scope :pay, -> { where(kind: "pay") }
  scope :overpaid, -> { where(kind: "overpaid") }
  scope :upcoming, -> { where(status: "upcoming") }
  scope :not_on_a_run, -> { where.missing(:payout_contribution) }

  # How long a requested report can wait before the person is reminded, once.
  REMIND_AFTER = 3.days

  # The reports someone has to send now, across their organizations: each
  # whose period is over (requested or not yet: the request waits for the
  # 7am job) or sent back, and not yet sent. My Home and My Payments.
  def self.reports_to_send(person_ids)
    pay.upcoming.joins(stipend: :organization)
       .where(organizations: { stipends_enabled: true }, person_id: person_ids)
       .where.not(stipends: { report: "none" }).where(reported_at: nil)
       .includes(:payout_contribution, stipend: :organization).order(:pay_on)
       .select { |payment| payment.report_open? && payment.period_ends_on <= payment.stipend.organization_today }
  end

  # Reports sent and waiting on a manager's approval, for one organization.
  def self.awaiting_approval(organization)
    pay.upcoming.where(organization: organization).where.not(reported_at: nil).where(approved_at: nil)
       .includes(:stipend, :person, :payout_contribution).select(&:waits_on_approval?)
  end

  def pay? = kind == "pay"
  def overpaid? = kind == "overpaid"
  def skipped? = status == "skipped"
  def paid_offline? = status == "paid_offline"

  def batch = payout_contribution&.payout_batch

  def on_run? = payout_contribution.present?

  # Paid: on a run that was submitted, or paid another way.
  def paid? = paid_offline? || (on_run? && !batch.open?)

  # Can its period and amount still follow the stipend's terms?
  def adjustable? = status == "upcoming" && !on_run?

  def period_words = Stipend.period_words(period_starts_on, period_ends_on)

  def period_over?(on = Date.current) = period_ends_on < on

  def waits_on_report?(on = Date.current)
    pay? && stipend.approval_applies? && adjustable? && reported_at.nil? && period_ends_on <= on
  end

  def waits_on_approval?
    pay? && stipend.approval_applies? && adjustable? && reported_at.present? && approved_at.nil?
  end

  # The person can still send or change the report: not approved, and the
  # payment not on a run or settled another way.
  def report_open? = pay? && adjustable? && approved_at.nil?

  # A report to send: the stipend asks for one, the period's last day has
  # come, and none is in.
  def report_wanted?(on = Date.current)
    pay? && stipend.reports? && status == "upcoming" && reported_at.nil? && period_ends_on <= on
  end

  # When the person was last requested to send the report: when it was
  # first requested, or when it was sent back.
  def report_last_requested_at = [ report_requested_at, returned_at ].compact.max

  # A reminder is due: the report was requested (or sent back) a few days
  # ago and is still not sent, and they haven't been reminded since.
  def report_reminder_due?(now = Time.current)
    asked = report_last_requested_at
    return false unless asked && reported_at.nil? && report_open?

    asked <= now - REMIND_AFTER && (report_reminded_at.nil? || report_reminded_at < asked)
  end

  # Ready for the run: its day has come, it isn't skipped or settled, its
  # report is approved where that applies, and it wasn't just taken off
  # this same draft.
  def ready_for_run?(on = Date.current, open_batch_id: nil)
    return false unless pay? && adjustable? && amount_cents.positive? && pay_on <= on
    return false if stipend.approval_applies? && approved_at.nil?
    return false if open_batch_id && last_payout_batch_id == open_batch_id

    true
  end

  # Where it stands, for its row: :paid, :paid_offline, :skipped, :on_run,
  # :waiting_on_approval, :waiting_on_report, :requested, or :upcoming.
  def state(on = Date.current)
    return :skipped if skipped?
    return :paid_offline if paid_offline?
    return (batch.open? ? :on_run : :paid) if on_run?
    return :waiting_on_approval if waits_on_approval?
    return :waiting_on_report if waits_on_report?(on)
    return :requested if report_requested_at.present? && reported_at.nil?

    :upcoming
  end

  STATE_WORDS = {
    paid: "Paid", paid_offline: "Paid another way", skipped: "Skipped", on_run: "On the payout run",
    waiting_on_approval: "Waiting on approval", waiting_on_report: "Waiting on the report",
    requested: "Report requested", upcoming: "Upcoming"
  }.freeze

  def state_words(on = Date.current)
    words = STATE_WORDS.fetch(state(on))
    case state(on)
    when :paid then "Paid #{(batch.funded_at || batch.updated_at).to_date.strftime('%B %-d')}"
    when :paid_offline then "Paid another way #{settled_at&.strftime('%B %-d')}".strip
    else words
    end
  end

  # The line's label on a payout run.
  def run_label
    overpaid? ? "Stipend paid over (#{stipend.title})" : "Stipend: #{stipend.title}, #{period_words}"
  end

  # Called from PayoutBatchService.settle_item_sources! when its run pays
  # out. Display only: the item posts the ledger payout.
  def mark_paid_via_payout_run!(reference_id: nil)
    update_columns(paid_at: Time.current, updated_at: Time.current)
  end

  def mark_unpaid_via_payout_run!
    update_columns(paid_at: nil, updated_at: Time.current)
  end
end
