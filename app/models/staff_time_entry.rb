# frozen_string_literal: true

# A unit of worked time logged by a staff member — either confirming (and
# optionally adjusting) a scheduled shift, or self-logging ad-hoc work they did
# on their own. Managers pull unpaid entries into a pay run; once pulled, the
# entry is tied to that batch and marked paid so it can't be paid twice.
class StaffTimeEntry < ApplicationRecord
  SOURCES = %w[shift manual].freeze

  belongs_to :organization
  belongs_to :person
  belongs_to :shift_assignment, optional: true
  belongs_to :payout_batch, optional: true
  belongs_to :approved_by, class_name: "User", optional: true
  belongs_to :offline_paid_by, class_name: "User", optional: true
  # The role this work was done as — the thing that prices the hours. Shift
  # confirmations inherit it from the shift; self-logged entries pick it.
  # Optional so genuinely role-less work falls back to the person's default rate.
  belongs_to :house_role, optional: true

  has_one :shift, through: :shift_assignment

  validates :source, inclusion: { in: SOURCES }
  validates :started_at, :ended_at, presence: true
  validate :ends_after_start
  # A reimbursement-only offline settlement (an expense check with no worked
  # time behind it) is the one entry allowed to carry zero hours.
  validates :hours, numericality: { greater_than: 0 }, unless: :offline_reimbursement_only?
  validate :house_role_belongs_to_org

  before_validation :compute_hours

  # "Paid" is either pulled into a pay run (payout_batch) or hand-marked as
  # settled outside CocoScout (offline_paid_at) — both make the entry
  # un-pullable and locked.
  scope :unpaid, -> { where(payout_batch_id: nil, offline_paid_at: nil) }
  scope :paid, -> { where.not(payout_batch_id: nil).or(where.not(offline_paid_at: nil)) }
  scope :pending, -> { where(approved_at: nil, payout_batch_id: nil, offline_paid_at: nil) }
  scope :approved, -> { where.not(approved_at: nil).where(payout_batch_id: nil, offline_paid_at: nil) }
  # Everything a manager has signed off on, whether or not it's since been paid —
  # backs the "view approved hours" history.
  scope :signed_off, -> { where.not(approved_at: nil) }
  scope :for_person, ->(person) { where(person_id: person) }
  scope :recent, ->(range) { where(started_at: range) }
  scope :chronological, -> { order(:started_at) }

  def paid?
    payout_batch_id.present? || offline_paid_at.present?
  end

  # Settled by hand outside CocoScout (payroll check, cash, …) rather than
  # through a pay run. No money moved through us — the mark is the record.
  def paid_offline?
    offline_paid_at.present? && payout_batch_id.nil?
  end

  # An offline settlement that was purely an expense reimbursement — no worked
  # time attached (e.g. an expense check imported from an external payroll).
  def offline_reimbursement_only?
    offline_reimbursement_cents.to_i.positive? && hours.to_f.zero?
  end

  # Everything this offline settlement actually handed over — wages plus any
  # reimbursement — when the import recorded true amounts. Nil when nothing
  # was recorded (price the hours by rate as usual).
  def offline_total_cents
    return nil if offline_amount_cents.nil? && offline_reimbursement_cents.nil?

    offline_amount_cents.to_i + offline_reimbursement_cents.to_i
  end

  def approved?
    approved_at.present?
  end

  # A worker's entry starts life "pending review", becomes "approved" once a
  # manager signs off, and finally "paid" when it's pulled into a pay run
  # (or marked as already paid outside CocoScout).
  def status
    return "paid" if paid?
    return "approved" if approved?

    "pending"
  end

  def status_label
    return "Paid outside CocoScout" if paid_offline?

    { "paid" => "Paid", "approved" => "Approved", "pending" => "Pending review" }[status]
  end

  # Record that these hours were already settled outside CocoScout. Marking
  # implies sign-off, so an entry straight from the pending queue gets approved
  # in the same stroke. paid_at is set so the entry reads as paid everywhere
  # the batch-paid ones do.
  # amount_cents records what was actually paid when the external system knows
  # better than our rates (historical imports); left nil, the hours price at
  # the member's rate as usual. reimbursement_cents is the expense money that
  # rode along in the same payment — the same "Reimbursement" component Pay
  # People records — kept apart from wages for year-end statements.
  def mark_paid_offline!(by_user, note: nil, paid_on: nil, amount_cents: nil, reimbursement_cents: nil)
    paid_time = paid_on.present? ? (Date.parse(paid_on.to_s).noon rescue Time.current) : Time.current
    update!(
      offline_paid_at: paid_time,
      offline_paid_by: by_user,
      offline_payment_note: note.presence,
      offline_amount_cents: amount_cents,
      offline_reimbursement_cents: reimbursement_cents,
      paid_at: paid_time,
      approved_at: approved_at || Time.current,
      approved_by: approved_by || by_user
    )
  end

  # Undo a mistaken offline-paid mark. The approval sticks — the hours were
  # still signed off — so the entry lands back in "approved", pullable again.
  # A reimbursement-only entry has no worked time to keep, so unmarking it
  # removes the record entirely.
  def unmark_paid_offline!
    return destroy! if offline_reimbursement_only?

    update!(offline_paid_at: nil, offline_paid_by: nil, offline_payment_note: nil,
            offline_amount_cents: nil, offline_reimbursement_cents: nil, paid_at: nil)
  end

  def compute_hours
    return if started_at.blank? || ended_at.blank?

    self.hours = ((ended_at - started_at) / 1.hour).round(2)
  end

  # The role that prices these hours: the entry's own role, else the shift's
  # (covers rows that predate the house_role column).
  #
  # Hours from a shift that covers more than one role are priced by the
  # shift's pay (ShiftPay): the role its rule or the scheduler's choice
  # names, whichever role the shift lists first. Hours someone logged as
  # another role keep that role.
  def effective_house_role
    shift_pay&.result&.rate_role || house_role || shift&.house_role
  end

  # The shift's pay, when these hours go by it; nil otherwise.
  def shift_pay(member = nil)
    doubled = shift
    return nil unless doubled&.doubled? && (house_role_id.nil? || house_role_id == doubled.house_role_id)

    @shift_pay ||= ShiftPay.for(doubled, member: member || organization.organization_staff_members.find_by(person_id: person_id))
  end

  # THE price of these hours for this person: the role's rate, or the rate
  # the scheduler entered for a shift of two roles.
  def amount_cents_for(member)
    custom = shift_pay(member)&.then { |pay| pay.result.rate_cents if pay.custom? }
    return (hours.to_d * custom).round if custom

    member.amount_cents_for(effective_house_role, hours: hours)
  end

  # "$20.00/hr" for these hours, as the pay pages show it.
  def rate_label_for(member)
    pay = shift_pay(member)
    return pay.result.rate_words if pay&.custom?

    member.rate_label_for(effective_house_role)
  end

  def rate_cents_for(member)
    pay = shift_pay(member)
    return pay.result.rate_cents if pay&.custom?

    member.rate_cents_for(effective_house_role)
  end

  private

  def ends_after_start
    return if started_at.blank? || ended_at.blank?
    # Reimbursement-only settlements carry no time span — start == end is the
    # zero-hour record.
    return if offline_reimbursement_only? && ended_at == started_at

    errors.add(:ended_at, "must be after the start time") if ended_at <= started_at
  end

  def house_role_belongs_to_org
    return if house_role_id.blank? || organization.blank?

    errors.add(:house_role, "isn't one of this organization's roles") unless organization.house_roles.exists?(id: house_role_id)
  end
end
