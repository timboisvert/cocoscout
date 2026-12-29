# frozen_string_literal: true

# Superadmin Finances, top of the page: the bills about to leave the
# company's bank, day by day, what the bank holds after each, and the one
# thing to do about it: how much to withdraw from Stripe, and the last day
# that gets it there in time (Tim, 2026-12-17: "you better take this much
# money out because these bills are coming in on these days").
#
# It reads what StripeWithdrawalPlan already knows (the bills, the bank's
# balance, what can move) and puts it in order of the calendar.
#
# A bill Tim paid himself and is paid back for has no day it must leave
# the bank: he chooses. When the bank can't hold it on its usual day, it
# waits until money that's coming can be there, and never makes the bank
# short for a bill that takes its own payment.
class BankTimeline
  # kind: :today, :withdraw (the last day to), :arrives, :bill, :pay_back
  # (one that waits), :income (money landing in Stripe).
  # after_cents: what the bank holds once it's happened, when that's known.
  # line: the Stripe line of a withdrawal already made, which can be marked
  # as arrived.
  Row = Data.define(:on, :kind, :label, :detail, :cents, :after_cents, :bill, :line) do
    def initialize(line: nil, **rest) = super
  end

  def initialize(plan:, money:, now: Time.current)
    @plan = plan
    @money = money
    @must = plan.must
    @can = plan.can
    @bank = plan.must.bank
    @today = now.in_time_zone.to_date
  end

  attr_reader :today

  #   :unasked     Stripe hasn't given its available balance
  #   :no_balance  the bank's balance hasn't been entered
  #   :nothing     the bank covers every bill coming
  #   :withdraw    withdraw suggested_cents by withdraw_on
  #   :stuck       the bank needs money, and none can leave Stripe
  def state
    return :unasked unless @can.known?
    return :no_balance unless balance_known?
    return :nothing if need_cents.zero?

    suggested_cents ? :withdraw : :stuck
  end

  def balance_known? = !@bank.balance_cents.nil?
  def least_cents = @bank.least_cents.to_i

  # The last day looked at: as far as BankMustMove looks.
  def through = @must.through || @today.next_month

  # The bills still ahead, soonest first.
  def bills = @bills ||= @must.bills.select { |bill| bill.due_on >= @today }

  # Paid by Tim and paid back from the bank, so the day is his to choose.
  def flexible?(bill)
    (bill.expected_from || (bill.record if bill.record.is_a?(CompanyExpense)))&.paid_by == "reimbursed"
  end

  # What the bank holds this morning: the balance entered, with what has
  # arrived and left since.
  def start_cents = @must.bank_on(@today - 1)

  # What a withdrawal has to bring so every bill is paid on its day and the
  # least to keep stays in the bank.
  def need_cents = need.first

  # The first day the bank would be short without one.
  def needed_on = need.last

  # What to withdraw: all the bank needs, or as much of it as can move.
  def suggested_cents
    return nil unless balance_known? && @can.any? && need_cents.positive?

    [ [ need_cents, StripeCanMove::LEAST_PAYOUT_CENTS ].max, @can.cents ].min
  end

  def covers_everything? = suggested_cents.to_i >= need_cents

  # The last day a withdrawal still reaches the bank before it's needed.
  # Today when that day has passed, or when only the least to keep is short.
  def withdraw_on
    return @today unless needed_on

    day = needed_on - 1
    day -= 1 while day > @today && !(BankHolidays.open?(day) && arrives(day) < needed_on)
    [ day, @today ].max
  end

  # The day a withdrawal made on a day reaches the bank.
  def arrives(day) = @money.business_days_after(day, BankMustMove::PAYOUT_BUSINESS_DAYS)

  # A withdrawal made today gets there after the money is needed.
  def late? = needed_on.present? && arrives(withdraw_on) >= needed_on

  def rows = walked[:rows]

  # Bills Tim is paid back for that wait for money still coming.
  def waiting = walked[:waiting]

  # The day those could be paid: when enough of what's coming can be in the
  # bank. Nil when what's coming doesn't cover them.
  def waiting_until
    return nil if waiting.empty?

    shortage = waiting.sum(&:cents) + least_cents - walked[:ends_at]
    total = 0
    @plan.later.find { |row| (total += row.cents) >= shortage }&.in_bank_on
  end

  # The first bill that takes its own payment the bank can't cover, even
  # after the withdrawal, and how far short the bank ends up.
  def short_row = rows.find { |row| row.kind == :bill && row.after_cents&.negative? }
  def short_cents = [ -rows.filter_map { |row| row.after_cents if row.kind == :bill }.min.to_i, 0 ].max

  # The last day banks are open before a day.
  def bank_day_before(day)
    day -= 1
    day -= 1 until BankHolidays.open?(day)
    day
  end

  # The least the bank holds after a bill, when that's under what's kept.
  def dips_to
    low = rows.select { |row| row.kind == :bill && row.after_cents }.min_by(&:after_cents)
    low if low && low.after_cents >= 0 && low.after_cents < least_cents
  end

  def next_bill = bills.first

  private

  # [what's needed, the first day it is]. The most the bank is ever short
  # of its bills and the least to keep, on any bill's day. Money arriving
  # the day a bill leaves isn't counted on for it.
  def need
    @need ||= begin
      return [ 0, nil ] unless balance_known?

      short_by_day = bills.map(&:due_on).uniq.sort.map do |day|
        [ day, bills.sum { |bill| bill.due_on <= day ? bill.cents : 0 } + least_cents - start_cents - on_the_way.sum { |on, cents, _| on < day ? cents : 0 } ]
      end
      under_least = least_cents - start_cents - on_the_way.sum { |_, cents, _| cents }
      [ [ short_by_day.map(&:last).max.to_i, under_least, 0 ].max, short_by_day.find { |_, cents| cents.positive? }&.first ]
    end
  end

  # Withdrawals made before today that haven't reached the bank: [day, cents].
  def on_the_way = @on_the_way ||= balance_known? ? @must.on_the_way_lines.select { |day, *| day >= @today } : []

  def walked
    @walked ||= begin
      known = balance_known?
      withdrawal = suggested_cents.to_i
      # On one day, a bill leaves before money arrives.
      events = bills.map { |bill| [ bill.due_on, 0, :bill, bill ] } + on_the_way.map { |day, cents, line| [ day, 1, :on_the_way, cents, line ] }
      events << [ arrives(withdraw_on), 1, :withdrawal, withdrawal ] if withdrawal.positive?

      balance = known ? start_cents : nil
      waiting = []
      rows = [ Row.new(on: @today, kind: :today, label: "In the bank", detail: start_detail, cents: nil, after_cents: balance, bill: nil) ]
      rows << Row.new(on: withdraw_on, kind: :withdraw, label: "Withdraw #{usd(withdrawal)} from Stripe", detail: withdraw_detail, cents: withdrawal, after_cents: nil, bill: nil) if withdrawal.positive?
      events.sort_by { |on, order, *| [ on, order ] }.each do |on, _, kind, what, line|
        if kind == :bill
          next waiting << what if known && flexible?(what) && balance - what.cents < least_cents

          balance -= what.cents if known
          rows << Row.new(on: on, kind: :bill, label: bill_label(what), detail: bill_detail(what), cents: what.cents, after_cents: balance, bill: what)
        else
          balance += what
          label = kind == :withdrawal ? "The withdrawal reaches the bank" : (what.positive? ? "A withdrawal already made reaches the bank" : "Money sent back to Stripe leaves the bank")
          rows << Row.new(on: on, kind: :arrives, label: label, detail: nil, cents: what, after_cents: balance, bill: nil, line: line)
        end
      end
      rows += income_rows
      result = { rows: rows, waiting: waiting, ends_at: balance.to_i }
      @walked = result
      day = waiting_until
      waiting.each do |bill|
        rows << Row.new(on: day, kind: :pay_back, label: bill_label(bill), cents: bill.cents, after_cents: nil, bill: bill,
                        detail: "Moved from #{bill.due_on.strftime('%B %-d')}. The bank can't cover it then, and the day is yours to choose.")
      end
      result.merge(rows: rows.each_with_index.sort_by { |row, index| [ row.on || Date.new(9999), index ] }.map(&:first))
    end
  end

  # Money of ours landing in Stripe that a later withdrawal can bring.
  def income_rows
    return [] unless @money.usage_so_far_cents.positive?

    lands = @money.usage_lands_on
    [ Row.new(on: lands, kind: :income, label: "#{@today.strftime('%B')}'s usage bills land in Stripe", cents: @money.usage_so_far_cents, after_cents: nil, bill: nil,
              detail: "#{usd(@money.usage_so_far_cents)} so far. Withdrawn that day, it's in the bank about #{arrives(lands).strftime('%B %-d')}.") ]
  end

  def start_detail
    return "Not entered yet." unless balance_known?
    return "The balance you entered today." if @bank.entered_on == @today

    "From the balance you entered on #{@bank.entered_on.strftime('%B %-d')}, with what has come and gone since."
  end

  def withdraw_detail
    return "It reaches the bank about #{arrives(withdraw_on).strftime('%B %-d')}." if withdraw_on == @today

    "The last day that gets it there in time. It reaches the bank about #{arrives(withdraw_on).strftime('%B %-d')}."
  end

  def bill_label(bill)
    return "#{bill.vendor} takes its payment" unless flexible?(bill)

    "Pay yourself back for #{(bill.expected_from || bill.record).description.presence || bill.vendor}"
  end

  def bill_detail(bill)
    case bill.kind
    when :received then "The bill is in."
    when :added then "Added by you."
    when :corrected then "Expected, changed by you."
    else
      from = bill.expected_from
      came = CompanyUpcomingBills.charged_on(from)
      words = "Expected, from #{from.period_month.strftime('%B')}'s bill"
      flexible?(bill) ? "#{words}. The day is yours to choose." : "#{words}, which came #{came.strftime('%B %-d')}."
    end
  end

  def usd(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
end
