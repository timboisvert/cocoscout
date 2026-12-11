# frozen_string_literal: true

# A fixed amount paid to someone on staff on a schedule, for work agreed on
# (Tim, 2026-12-11). Its terms are its own, copied from the organization's
# StipendRules when it was set up; a change to the rules doesn't reach it.
#
# Pay days: monthly, twice a month and a number of times a month pay on
# pay_days (days of the month; 31 means the last day); weekly and every two
# weeks pay on pay_weekday (every two weeks counts from the first such day
# on or after starts_on).
#
# What a payment covers: "worked" pays on each pay day for the time since
# the pay day before (January 1 pays for December); "ahead" pays on each pay
# day for the time until the next one, and on the start day itself when
# that isn't a pay day.
#
# The amount: for the month, split evenly across its pay days ("month", only
# for schedules by day of the month), or for each payment. A part period is
# paid by its days ("prorate") or in full; days paused are never paid.
class Stipend < ApplicationRecord
  FREQUENCIES = StipendRules::OPTIONS["frequency"]
  BY_DAY_OF_MONTH = %w[monthly twice_monthly times_monthly].freeze
  # How far ahead payments are listed (and made into rows).
  HORIZON_DAYS = 62

  belongs_to :organization
  belongs_to :person
  belongs_to :created_by, class_name: "User", optional: true
  has_many :amount_changes, -> { order(:effective_on) }, class_name: "StipendAmountChange", dependent: :destroy, inverse_of: :stipend
  has_many :payments, class_name: "StipendPayment", dependent: :destroy, inverse_of: :stipend

  validates :title, presence: true
  validates :amount_cents, numericality: { only_integer: true, greater_than: 0 }
  validates :frequency, inclusion: { in: FREQUENCIES }
  validates :amount_basis, inclusion: { in: StipendRules::OPTIONS["amount_basis"] }
  validates :pays_for, inclusion: { in: StipendRules::OPTIONS["pays_for"] }
  validates :partial, inclusion: { in: StipendRules::OPTIONS["partial"] }
  validates :report, inclusion: { in: StipendRules::OPTIONS["report"] }
  validates :starts_on, presence: true
  validate :pay_days_fit_frequency
  validate :ends_after_start
  validate :person_is_on_staff, on: :create

  scope :running, ->(on = Date.current) { where("stipends.ends_on IS NULL OR stipends.ends_on >= ?", on - HORIZON_DAYS) }

  def by_day_of_month? = BY_DAY_OF_MONTH.include?(frequency)

  # Weekly and every two weeks are always for each payment: a month has
  # four or five of them.
  def per_month? = by_day_of_month? && amount_basis == "month"

  def ended?(on = Date.current) = ends_on.present? && ends_on < on

  def paused?(on = Date.current) = paused_from.present? && paused_from <= on && (paused_until.nil? || paused_until >= on)

  def staff_member = organization.organization_staff_members.find_by(person_id: person_id)

  # Does the report hold the payment until a manager approves it? Never for
  # paid ahead: the work it would approve hasn't happened yet.
  def approval_applies? = report != "none" && approval_required? && pays_for == "worked"

  def reports? = report != "none"

  # The amount in force on a date: the latest change on or before it.
  def amount_cents_on(date)
    change = amount_changes.to_a.reverse.find { |c| c.effective_on <= date }
    change ? change.amount_cents : amount_cents
  end

  # The pay days between two dates, in order.
  def pay_dates_between(from, to)
    return [] if from > to

    if by_day_of_month?
      dates = []
      month = from.beginning_of_month
      while month <= to
        Array(pay_days).sort.each do |day|
          date = day.to_i >= StipendRules::LAST_DAY ? month.end_of_month : Date.new(month.year, month.month, [ day.to_i, month.end_of_month.day ].min)
          dates << date if date.between?(from, to)
        end
        month = month.next_month
      end
      dates.uniq.sort
    elsif frequency == "weekly"
      first = from + ((pay_weekday.to_i - from.wday) % 7)
      (first..to).step(7).to_a
    else
      anchor = biweekly_anchor
      offset = ((from - anchor).to_i % 14)
      first = offset.zero? ? from : from + (14 - offset)
      (first..to).step(14).to_a
    end
  end

  def previous_pay_date(date) = pay_dates_between(date - 70, date - 1).last
  def next_pay_date(date) = pay_dates_between(date + 1, date + 70).first

  # Every payment the terms call for with a pay day on or before `through`:
  # [{ pay_on:, period_starts_on:, period_ends_on:, amount_cents: }].
  def expected_payments(through: Date.current + HORIZON_DAYS)
    last_day = [ through, ends_on && (pays_for == "worked" ? (next_pay_date(ends_on - 1) || ends_on) : ends_on) ].compact.min
    rows = []
    if pays_for == "worked"
      pay_dates_between(starts_on, last_day).each do |pay_on|
        previous = previous_pay_date(pay_on)
        full_start = previous ? worked_through(previous) + 1 : starts_on
        row = build_row(pay_on, full_start, worked_through(pay_on))
        rows << row if row
      end
    else
      dates = pay_dates_between(starts_on, last_day)
      dates.unshift(starts_on) unless dates.first == starts_on || starts_on > last_day
      dates.each do |pay_on|
        full_start = pay_on == starts_on && !pay_dates_between(starts_on, starts_on).any? ? (previous_pay_date(starts_on) || starts_on) : pay_on
        full_end = (next_pay_date(pay_on) || (pay_on + 30)) - 1
        row = build_row(pay_on, full_start, full_end)
        rows << row if row
      end
    end
    rows
  end

  # Makes this stipend's payments match its terms, through the horizon. A
  # payment already on a run, paid another way, skipped, or set by hand
  # stays as it is; one no longer called for goes (or, carrying a report,
  # is skipped with a note).
  def sync_payments!(through: Date.current + HORIZON_DAYS)
    expected = expected_payments(through: through).index_by { |row| row[:pay_on] }
    existing = payments.where(kind: "pay").includes(:payout_contribution).index_by(&:pay_on)

    transaction do
      expected.each do |pay_on, row|
        payment = existing[pay_on]
        if payment.nil?
          payments.create!(row.merge(kind: "pay", organization_id: organization_id, person_id: person_id))
        elsif payment.adjustable?
          attrs = row.slice(:period_starts_on, :period_ends_on)
          attrs[:amount_cents] = row[:amount_cents] unless payment.amount_set_by_hand?
          payment.update!(attrs) if attrs.any? { |key, value| payment[key] != value }
        end
      end

      existing.each do |pay_on, payment|
        next if expected.key?(pay_on) || !payment.adjustable?

        if payment.reported_at || payment.report_note.present?
          payment.update!(status: "skipped", note: "No longer due after the stipend's terms changed.", settled_at: Time.current)
        else
          payment.destroy!
        end
      end
    end
    payments.reset
  end

  # Requests the reports whose period is over and that weren't requested
  # yet, and notifies the person: from the 7am job, and right away when a
  # stipend is set up or changed so that a period is already over (Tim,
  # 2026-12-11: started on November 1, set up on December 11).
  def request_due_reports!(on = organization_today)
    return [] unless reports?

    payments.pay.where(report_requested_at: nil, reported_at: nil).where(period_ends_on: ..on)
            .includes(:payout_contribution).select { |p| p.report_wanted?(on) }.each do |payment|
      payment.update!(report_requested_at: Time.current)
      StipendNotices.report_requested(payment)
    end
  end

  # Today where the organization is.
  def organization_today
    zone = ActiveSupport::TimeZone[organization.time_zone.to_s] || Time.zone
    Time.current.in_time_zone(zone).to_date
  end

  # Ends it on a date. Paid ahead past that date comes off the person's next
  # pay: a negative "overpaid" payment of its own.
  def end_on!(date, by: nil)
    transaction do
      update!(ends_on: date)
      sync_payments!
      record_overpaid!(date) if pays_for == "ahead"
    end
  end

  # What the schedule says in a sentence: "$1,000.00 per month, paid on the
  # 1st for the month before".
  def terms_words
    money = ActiveSupport::NumberHelper.number_to_currency(current_amount_cents / 100.0)
    amount = if by_day_of_month?
      per_month? ? "#{money} per month" : "#{money} per payment"
    else
      "#{money} per payment"
    end
    when_words = case frequency
    when "monthly" then "paid on #{StipendRules.day_words(pay_days.first)} of each month"
    when "twice_monthly", "times_monthly" then "paid on #{StipendRules.days_words(pay_days)} of each month"
    when "weekly" then "paid every #{Date::DAYNAMES[pay_weekday.to_i]}"
    else "paid every other #{Date::DAYNAMES[pay_weekday.to_i]}"
    end
    covers = if pays_for == "worked"
      frequency == "monthly" ? "for the month before" : "for the time since the pay day before"
    else
      frequency == "monthly" ? "for the month ahead" : "for the time until the next pay day"
    end
    "#{amount}, #{when_words} #{covers}"
  end

  def current_amount_cents(on = Date.current) = amount_cents_on(on)

  # "December 2026" for a whole month, else "December 1 – 15, 2026".
  def self.period_words(from, to)
    if from == from.beginning_of_month && to == from.end_of_month
      from.strftime("%B %Y")
    elsif from.month == to.month && from.year == to.year
      "#{from.strftime('%B %-d')} – #{to.day}, #{to.year}"
    elsif from.year == to.year
      "#{from.strftime('%B %-d')} – #{to.strftime('%B %-d, %Y')}"
    else
      "#{from.strftime('%B %-d, %Y')} – #{to.strftime('%B %-d, %Y')}"
    end
  end

  private

  def build_row(pay_on, full_start, full_end)
    covered_start = [ full_start, starts_on ].max
    covered_end = [ full_end, ends_on ].compact.min
    return nil if covered_end < covered_start

    full_days = (full_end - full_start).to_i + 1
    covered = (covered_start..covered_end).to_a
    paid_days = covered.reject { |day| paused_on?(day) }
    return nil if paid_days.empty?

    full_amount = full_period_cents(pay_on, full_start)
    fraction = if paid_days.size < covered.size || partial == "prorate"
      Rational(paid_days.size, full_days)
    else
      1
    end
    fraction = [ fraction, 1 ].min
    cents = (full_amount * fraction).round
    return nil unless cents.positive?

    { pay_on: pay_on, period_starts_on: covered_start, period_ends_on: covered_end, amount_cents: cents }
  end

  # The last day a work-already-done payment covers: the day before its pay
  # day ("January 1 pays for December"), or the pay day itself when it is
  # paid on the last day of the month ("December 31 pays for December").
  def worked_through(pay_on)
    last_day = Array(pay_days).map(&:to_i).include?(StipendRules::LAST_DAY) && pay_on == pay_on.end_of_month
    by_day_of_month? && last_day ? pay_on : pay_on - 1
  end

  def paused_on?(day)
    paused_from.present? && day >= paused_from && (paused_until.nil? || day <= paused_until)
  end

  # A whole period's amount: the month's amount split evenly across its pay
  # days (the odd cents go to the earliest ones), or the amount per payment.
  def full_period_cents(pay_on, full_start)
    amount = amount_cents_on(full_start)
    return amount unless per_month?

    month_days = pay_dates_between(pay_on.beginning_of_month, pay_on.end_of_month)
    count = [ month_days.size, 1 ].max
    index = month_days.index(pay_on) || 0
    (amount / count) + (index < amount % count ? 1 : 0)
  end

  def biweekly_anchor
    starts_on + ((pay_weekday.to_i - starts_on.wday) % 7)
  end

  def record_overpaid!(date)
    payments.where(kind: "pay").where("period_ends_on > ?", date).includes(payout_contribution: :payout_batch).find_each do |payment|
      # Paid, or on a run (a draft's line keeps its amount): either way the
      # days after the end come back off the person's pay.
      next unless payment.paid? || payment.on_run?

      days = (payment.period_ends_on - payment.period_starts_on).to_i + 1
      over_days = (payment.period_ends_on - date).to_i
      over = (payment.amount_cents * Rational(over_days, days)).round
      next unless over.positive?

      payments.find_or_create_by!(kind: "overpaid", pay_on: date) do |row|
        row.organization_id = organization_id
        row.person_id = person_id
        row.period_starts_on = date + 1
        row.period_ends_on = payment.period_ends_on
        row.amount_cents = -over
        row.note = "Paid ahead for #{Stipend.period_words(date + 1, payment.period_ends_on)}, after the stipend ended."
      end
    end
  end

  def pay_days_fit_frequency
    if by_day_of_month?
      days = Array(pay_days).map(&:to_i)
      errors.add(:pay_days, "need at least one day of the month") if days.empty?
      errors.add(:pay_days, "must be the 1st to the 28th, or the last day") if days.any? { |d| !(1..28).cover?(d) && d != StipendRules::LAST_DAY }
      errors.add(:pay_days, "must be two days of the month") if frequency == "twice_monthly" && days.uniq.size != 2
      errors.add(:pay_days, "must be one day of the month") if frequency == "monthly" && days.size != 1
    else
      errors.add(:pay_weekday, "needs a day of the week") unless (0..6).cover?(pay_weekday.to_i) && !pay_weekday.nil?
    end
  end

  def ends_after_start
    errors.add(:ends_on, "must be on or after the start") if ends_on && starts_on && ends_on < starts_on
  end

  def person_is_on_staff
    return if organization.nil? || person_id.nil?
    return if organization.organization_staff_members.active.exists?(person_id: person_id)

    errors.add(:person, "must be on staff")
  end
end
