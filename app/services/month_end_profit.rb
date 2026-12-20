# frozen_string_literal: true

# What this month is still owed, for Profit's This month (Tim, 2026-12-20:
# "for this month it should include the expected ones as well ... You know
# what we have to pay people. You know what people are gonna pay us").
# CocoScoutFinances adds each part to its own stream, marked expected, so
# the month's tiles are what it will likely end at:
#
#   tickets      for each show left this month, what it has sold so far,
#                grown by how late last month's shows sold (a show a week
#                out had sold about this share a week out), net of the card
#                processing Stripe takes
#   pro, usage   each organization's bill for this month, not sent yet, as
#                its bill will charge it: Pro on the monthly bill, and the
#                people it pays through CocoScout (UsageRules), at least as
#                many as last month (payout runs come through the month),
#                with the bank debits, withdrawals, and email credits so far
#   Stripe       its fees still to come for this month (StripeFeesToCome)
#   bills        each monthly bill on Costs for last month with none yet for
#                this one, at last month's amount
class MonthEndProfit
  TICKET_TYPES = %w[ticket_fee ticket_processing processing_cost].freeze
  # A show far off has sold little; never multiply what it has by more than
  # four, so one early sale doesn't become a sellout.
  LEAST_SHARE = 0.25

  Bill = Data.define(:organization, :pro_cents, :staff, :others, :fees_cents) do
    def usage_cents = staff * StaffBillingService::PER_ACTIVE_STAFF_CENTS + others * PerformerBillingService::PER_ACTIVE_PERFORMER_CENTS + fees_cents
  end

  def initialize(now: Time.current)
    @today = now.in_time_zone.to_date
    @month = @today.beginning_of_month
  end

  def last_month = @month.prev_month

  # What still comes in, and goes out, by stream. Cents above zero.
  def tickets_cents = @tickets_cents ||= tickets_to_come_cents
  def pro_cents = bills.sum(&:pro_cents)
  def usage_cents = bills.sum(&:usage_cents)
  def stripe_fees_cents = @stripe_fees_cents ||= StripeFeesToCome.new(now: @today.in_time_zone.change(hour: 12)).this_month_cents

  # [[vendor, category, cents], ...]
  def costs = @costs ||= costs_to_come
  def costs_cents = costs.sum(&:last)

  def net_cents = tickets_cents + pro_cents + usage_cents - stripe_fees_cents - costs_cents

  # [[words, cents], ...], each signed as it moves the profit, for the window.
  def lines
    [
      [ "Tickets still to sell", tickets_cents ],
      [ "Pro on bills still to be sent", pro_cents ],
      [ "Usage on bills still to be sent", usage_cents ],
      [ "Stripe's fees still to come", -stripe_fees_cents ],
      *costs.map { |vendor, _, cents| [ vendor, -cents ] }
    ].reject { |_, cents| cents.zero? }
  end

  def basis
    people = bills.select { |bill| bill.usage_cents.positive? }
                  .map { |bill| "#{bill.organization.name}: #{bill.staff} staff and #{bill.others} others" }
    words = +"Tickets go by how #{last_month.strftime('%B')}'s shows sold. Each bill still to be sent charges the people paid this month, at least as many as in #{last_month.strftime('%B')}"
    words << " (#{people.to_sentence})" if people.any?
    words << ". Stripe's fees and our own bills are #{last_month.strftime('%B')}'s."
  end

  # This month's bills not sent yet: one per organization billed for usage
  # or for Pro on the monthly bill.
  def bills
    @bills ||= begin
      sent = BillingInvoice.where(kind: "usage").where.not(status: "void").to_a.select { |bill| bill.covered_month == @month }.map(&:organization_id)
      staff_now, others_now = counts(@month)
      staff_then, others_then = counts(last_month)
      ids = (staff_now.keys + others_now.keys + staff_then.keys + others_then.keys + Organization.where.not(pro_monthly_from: nil).pluck(:id)).uniq - sent
      Organization.where(id: ids).select { |org| org.bills_usage? || org.pro_on_monthly_bill? }.map do |org|
        usage = org.bills_usage?
        Bill.new(organization: org, pro_cents: UsageRules.pro_cents(org, @month),
                 staff: usage ? [ staff_now[org.id].to_i, staff_then[org.id].to_i ].max : 0,
                 others: usage ? [ others_now[org.id].to_i, others_then[org.id].to_i ].max : 0,
                 fees_cents: usage ? UsageRules.fees_cents(org, @month) - UsageRules.pro_cents(org, @month) : 0)
      end
    end
  end

  private

  def counts(month)
    [ StaffActivation.for_month(month).group(:organization_id).count, PerformerActivation.for_month(month).group(:organization_id).count ]
  end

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

  def costs_to_come
    here = CompanyExpense.counted_in(@month.in_time_zone.all_month).pluck(:vendor)
    CompanyExpense.confirmed.where(period_month: last_month, covers_months: 1).where.not(vendor: here)
                  .group(:vendor, :category).sum(:amount_cents).reject { |_, cents| cents.zero? }
                  .sort_by { |_, cents| -cents }.map { |(vendor, category), cents| [ vendor, category, cents ] }
  end
end
