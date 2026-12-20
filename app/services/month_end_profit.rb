# frozen_string_literal: true

# What this month's profit is likely to be when it ends, for the Profit
# tile on superadmin Finances (Tim, 2026-12-20: "if it's this month, then
# make it a projection of what we anticipate the profit to be"). It starts
# from the profit counted so far, which already has every ticket sold for
# this month's shows, and adds what the month is still owed:
#
#   tickets still to sell   for each show left this month, what it has sold
#                           so far, grown by how late last month's shows
#                           sold (a show a week out had sold about this
#                           share of its tickets a week out)
#   usage bills to come     each organization billed for last month and not
#                           yet for this one, at last month's amount
#   Stripe's fees to come   StripeFeesToCome, this month's part
#   bills to come           each monthly bill on Costs for last month with
#                           none yet for this one, at last month's amount
#
# Every line is a guess from last month, and the page says so.
class MonthEndProfit
  TICKET_TYPES = %w[ticket_fee ticket_processing processing_cost].freeze
  # A show far off has sold little; never multiply what it has by more than
  # four, so one early sale doesn't become a sellout.
  LEAST_SHARE = 0.25

  def initialize(finances, now: Time.current)
    @finances = finances
    @today = now.in_time_zone.to_date
    @month = @today.beginning_of_month
  end

  def so_far_cents = @finances.net_cents

  # [[words, cents], ...], each signed as it moves the profit.
  def lines
    @lines ||= [
      [ "Tickets still to sell", tickets_to_come_cents ],
      [ "Usage bills to come", usage_to_come_cents ],
      [ "Stripe's fees to come", -stripe_fees_to_come_cents ],
      *bills_to_come.map { |vendor, cents| [ vendor, -cents ] }
    ].reject { |_, cents| cents.zero? }
  end

  # How the lines are guessed, in a sentence for under them.
  def basis = "Each from #{last_month.strftime('%B')}: tickets by how its shows sold, bills at its amounts."

  def cents = so_far_cents + lines.sum(&:last)

  private

  def last_month = @month.prev_month

  def tickets_to_come_cents
    entries = CocoScoutLedgerEntry.where(source_type: "TicketOrder", entry_type: TICKET_TYPES)
    before = entries.where(applies_on: last_month..last_month.end_of_month).pluck(:applies_on, :occurred_at, :amount_cents)
    total = before.sum(&:last)
    return 0 unless total.positive?

    by_days = before.map { |on, at, amount| [ (on - at.in_time_zone.to_date).to_i, amount ] }
    share = ->(days) { [ by_days.sum { |early, amount| early >= days ? amount : 0 } / total.to_f, LEAST_SHARE ].max }
    ahead = entries.where(applies_on: (@today + 1)..@month.end_of_month).group(:applies_on).sum(:amount_cents)
    ahead.sum { |on, sold| sold.positive? ? (sold / share.call((on - @today).to_i) - sold).round : 0 }
  end

  def usage_to_come_cents
    bills = BillingInvoice.where(kind: "usage", status: %w[paid open]).where.not(id: BillingInvoice.duplicate_ids).to_a
    month_of = ->(bill) { bill.earned_at.to_date.beginning_of_month }
    billed = bills.select { |bill| month_of.call(bill) == @month }.map(&:organization_id)
    bills.select { |bill| month_of.call(bill) == last_month && !billed.include?(bill.organization_id) }.sum(&:amount_due_cents)
  end

  def stripe_fees_to_come_cents = StripeFeesToCome.new(now: @today.in_time_zone.change(hour: 12)).this_month_cents

  def bills_to_come
    here = CompanyExpense.counted_in(@month.in_time_zone.all_month).pluck(:vendor)
    CompanyExpense.confirmed.where(period_month: last_month, covers_months: 1).where.not(vendor: here)
                  .group(:vendor).sum(:amount_cents).reject { |_, cents| cents.zero? }.sort_by { |_, cents| -cents }
  end
end
