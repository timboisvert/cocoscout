# frozen_string_literal: true

# Must move: what the company's bank needs from Stripe, so every bill
# CocoScout runs up is covered until the next money can reach it:
#
#   the bills due by then + the least to keep in the bank
#   - what's in the bank (and withdrawals on their way there)
#
# Never below zero. It says nothing about what Stripe can spare: that's
# StripeCanMove, which no bill here ever lowers.
#
# Nothing is assumed. Without the bank's balance, the least to keep, or a
# day to look to, there's no number, and missing says which.
class BankMustMove
  # Stripe's standard payout reaches a bank in about this long.
  PAYOUT_BUSINESS_DAYS = 2

  MISSING = { balance: "the bank's balance", least: "the least to keep in the bank", through: "the day to look ahead to" }.freeze

  # money: CocoScoutMoneyNow, which knows when the usage bills land.
  def initialize(money:, bank: CompanyBank.current, now: Time.current)
    @money = money
    @bank = bank
    @today = now.in_time_zone.to_date
  end

  attr_reader :bank

  def cents
    return nil if missing.any?

    [ bills_cents + bank.least_cents - in_bank_cents, 0 ].max
  end

  def known? = missing.empty?

  def missing
    @missing ||= { balance: bank.balance_cents, least: bank.least_cents, through: through }.select { |_, value| value.nil? }.keys
  end

  def missing_words = missing.map { |key| MISSING.fetch(key) }

  # The last day that counts: one Tim chose and hasn't passed, or the day a
  # withdrawal of the next usage bills could reach the bank.
  def through
    chosen_through || worked_out_through
  end

  def chosen_through
    bank.through_on if bank.through_on && bank.through_on >= @today
  end

  # Usage is billed on the 1st and takes a few days to land; a withdrawal
  # made that day takes two more. Nil when no usage bill is coming.
  def worked_out_through
    lands = usage_lands_on
    lands && @money.business_days_after([ lands, @today ].max, PAYOUT_BUSINESS_DAYS)
  end

  def usage_lands_on
    @usage_lands_on ||= @money.coming_in.select { |row| row.invoice.kind == "usage" }.filter_map(&:lands_on).max ||
                        (@money.usage_lands_on if @money.usage_so_far_cents.positive?)
  end

  def upcoming
    @upcoming ||= CompanyUpcomingBills.new(counted_from: counted_from, through: through || @today.next_month, paid_after: bank.entered_on, today: @today)
  end

  def bills = upcoming.bills
  def bills_cents = upcoming.total_cents

  # A bill due since the balance was entered isn't in that balance yet.
  def counted_from = [ bank.entered_on, @today ].compact.min

  # Withdrawals that hadn't reached the bank when its balance was entered,
  # less money sent back to Stripe since: [day, cents], soonest first. One
  # marked as arrived (CompanyBank.arrived_ids) is in the balance already.
  def on_the_way = on_the_way_lines.map { |day, cents, _| [ day, cents ] }

  # The same with the Stripe line each one is: [day, cents, line].
  def on_the_way_lines = moving.reject { |_, _, line| arrived_ids.include?(line.id) }

  # The ones marked as arrived that would otherwise still count.
  def arrived_lines = moving.select { |_, _, line| arrived_ids.include?(line.id) }

  def moving
    return [] unless bank.entered_on

    @moving ||= StripeBalanceTransaction.where(category: %w[payout_to_bank added_from_bank], occurred_at: (bank.entered_on - 10.days).beginning_of_day..)
                                        .order(:occurred_at).filter_map do |line|
      sent = line.occurred_at.in_time_zone.to_date
      day = line.category == "payout_to_bank" ? @money.business_days_after(sent, PAYOUT_BUSINESS_DAYS) : sent
      [ day, -line.net_cents, line ] if day > bank.entered_on
    end
  end

  def arrived_ids = @arrived_ids ||= CompanyBank.arrived_ids

  def on_the_way_cents = on_the_way.sum(&:last)

  # What's in the bank once everything on its way has arrived.
  def in_bank_cents = bank.balance_cents + on_the_way_cents

  # What the bank would hold at the end of a day, with no other withdrawal.
  def bank_on(day)
    bank.balance_cents + on_the_way.sum { |on, cents| on <= day ? cents : 0 } - bills.sum { |bill| bill.due_on <= day ? bill.cents : 0 }
  end

  # The bills still ahead, soonest first.
  def next_bills = bills.select { |bill| bill.due_on >= @today }
end
