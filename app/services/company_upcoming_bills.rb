# frozen_string_literal: true

# The bills about to leave the company's bank for CocoScout, soonest first.
# Nothing tells CocoScout what's coming, so each monthly vendor's last bill
# on the Costs page is carried forward: the same amount, the same day of the
# next month, marked expected (Tim, 2026-12-16). One Tim paid and is paid
# back for leaves the bank on the 1st (leaves_bank_on). Each can be corrected or
# removed, and others added (CompanyUpcomingBill). When the real bill is on
# the Costs page, it takes the expected one's place.
#
# A vendor is monthly when its last bill's month and the month before both
# have one, so a one-time cost is never expected again. One with no bill in
# the last two months has stopped.
class CompanyUpcomingBills
  STOPPED_AFTER = 62.days

  # kind: :expected (carried forward), :corrected (an expected one Tim
  # changed), :added (by hand), :received (on the Costs page already).
  Bill = Data.define(:vendor, :cents, :due_on, :kind, :expected_from, :expected_on, :record) do
    # The same on every load, for the page's ids.
    def key = record ? "bill-#{record.class.name.underscore}-#{record.id}" : "bill-expected-#{expected_from.id}-#{expected_on.iso8601}"
    def editable? = kind != :received
  end

  # counted_from: the first day not already in the bank's balance.
  # paid_after: a bill marked paid by this day is in the balance already.
  def initialize(counted_from:, through:, paid_after: nil, today: Date.current)
    @from = counted_from
    @through = through
    @paid_after = paid_after
    @today = today
  end

  def bills
    @bills ||= (received + expected + added).sort_by { |bill| [ bill.due_on, bill.vendor, -bill.cents ] }
  end

  def total_cents = bills.sum(&:cents)

  # Expected ones Tim said aren't coming, so one can be put back.
  def removed
    carried.filter_map { |bill| corrections[[ bill.expected_from.id, bill.expected_on ]] if in_range(bill) }.select(&:removed?)
  end

  # What leaves the bank for a bill: all of one the company paid itself, or
  # CocoScout's share of one it pays Tim back for.
  def self.leaves_bank_cents(expense)
    expense.paid_by == "reimbursed" ? expense.amount_cents : expense.bill_total_cents.to_i
  end

  # The day a bill was paid, or the day it was billed when nobody recorded
  # that. Nil when it has neither.
  def self.charged_on(expense) = expense.paid_on || expense.billed_on

  # The day a bill leaves the company's bank. One Tim paid himself leaves
  # his own account that day, and the company's on the 1st of the next
  # month, when it pays him back (Tim, 2026-12-16).
  def self.leaves_bank_on(expense)
    day = charged_on(expense)
    expense.paid_by == "reimbursed" ? day&.next_month&.beginning_of_month : day
  end

  private

  def received
    # A month back too, for one that's paid back later than it was charged.
    CompanyExpense.confirmed.where("COALESCE(paid_on, billed_on) BETWEEN ? AND ?", @from.prev_month.beginning_of_month, @through).filter_map do |expense|
      leaves_on = self.class.leaves_bank_on(expense)
      cents = self.class.leaves_bank_cents(expense)
      next if cents.zero? || !leaves_on.between?(@from, @through)
      next if @paid_after && expense.paid_by == "company" && expense.paid_on && expense.paid_on <= @paid_after

      Bill.new(vendor: expense.vendor, cents: cents, due_on: leaves_on, kind: :received, expected_from: nil, expected_on: nil, record: expense)
    end
  end

  def expected
    carried.filter_map do |bill|
      correction = corrections[[ bill.expected_from.id, bill.expected_on ]]
      next in_range(bill) if correction.nil?
      next if correction.removed?

      in_range(bill.with(vendor: correction.vendor, cents: correction.amount_cents, due_on: correction.due_on, kind: :corrected, record: correction))
    end
  end

  def added
    CompanyUpcomingBill.by_hand.where(due_on: @from..@through).map do |row|
      Bill.new(vendor: row.vendor, cents: row.amount_cents, due_on: row.due_on, kind: :added, expected_from: nil, expected_on: nil, record: row)
    end
  end

  # Every monthly vendor's last bill, on each month's day. A month past the
  # end too, since a correction can bring one forward; in_range decides.
  def carried
    @carried ||= monthly_vendors_last_bills.flat_map do |expense|
      cents = self.class.leaves_bank_cents(expense)
      next [] if cents.zero?

      day = self.class.leaves_bank_on(expense)
      (1..).lazy.map { |months| day.next_month(months) }.take_while { |on| on <= @through.next_month }.map do |on|
        Bill.new(vendor: expense.vendor, cents: cents, due_on: on, kind: :expected, expected_from: expense, expected_on: on, record: nil)
      end.to_a
    end
  end

  def monthly_vendors_last_bills
    CompanyExpense.confirmed.where("COALESCE(paid_on, billed_on) >= ?", @today - STOPPED_AFTER - 2.months).group_by(&:vendor).filter_map do |_, bills|
      last = bills.max_by { |bill| [ self.class.charged_on(bill), bill.id ] }
      next if self.class.charged_on(last) < @today - STOPPED_AFTER

      last if bills.any? { |bill| bill.period_month == last.period_month.prev_month }
    end
  end

  def corrections
    @corrections ||= CompanyUpcomingBill.where(expected_from_id: monthly_vendors_last_bills.map(&:id)).index_by { |row| [ row.expected_from_id, row.expected_on ] }
  end

  def in_range(bill) = bill.due_on.between?(@from, @through) ? bill : nil
end
