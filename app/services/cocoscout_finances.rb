# frozen_string_literal: true

# CocoScout's own money for a period, for superadmin Finances: what it earned
# and spent, stream by stream and month by month, what moved to and from its
# bank, and who paid it. Read from CocoScout's ledger (CocoScoutLedgerEntry),
# never from the theaters' money, plus the bills it has sent and not yet been
# paid: a bill is earned in the month it covers, and whether it's paid is a
# question of collecting it (Tim, 2026-11-01). The ledger itself stays cash,
# since it has to match Stripe to the cent. What CocoScout costs to run
# outside Stripe (Amazon, Claude: CompanyExpense, from the Costs page) is
# added on top the same way, each bill in the month it's for.
#
# Two kinds of cost, kept apart (Tim, 2026-11-05):
#   Stripe's fees          tied to payments. The money came in with a
#                          payment and part of it went on to Stripe; with
#                          no payments there are none.
#   building and running   Amazon, Claude, GitHub: what it costs to bring
#                          CocoScout into existence and keep it up, owed
#                          with or without a single payment.
# Earned less Stripe's fees is what payments left us (#after_stripe_cents);
# less building and running is profit (#net_cents).
class CocoScoutFinances
  PERIODS = {
    "this_month" => "This month", "last_month" => "Last month", "last_30_days" => "Last 30 days",
    "this_year" => "This year", "all_time" => "All time"
  }.freeze

  attr_reader :period

  # expected: for This month, also what the month is still owed (bills not
  # sent yet, tickets still to sell, fees and bills still to come), each in
  # its own stream and marked expected (MonthEndProfit; Tim, 2026-12-20).
  def initialize(period = "this_month", now: Time.current, give_back: nil, expected: false)
    # A named period, or one month ("2026-10").
    @period = PERIODS.key?(period) || month_period?(period) ? period : "this_month"
    @now = now
    @give_back = give_back
    @expected = expected && @period == "this_month"
  end

  # What's still to come this month, or nil.
  def expected
    return @month_end if defined?(@month_end)

    @month_end = @expected ? MonthEndProfit.new(now: @now) : nil
  end

  # The profit counted so far, without what's expected.
  def counted_net_cents = net_cents - expected_part(:net_cents)

  # One of the expected amounts, or 0 when nothing is expected.
  def expected_part(name) = expected ? expected.public_send(name) : 0

  def month_period?(value) = value.to_s.match?(/\A\d{4}-(0[1-9]|1[0-2])\z/)

  # "October 2026" for a month, else the period's name.
  def label
    month_period?(period) ? Date.strptime(period, "%Y-%m").strftime("%B %Y") : PERIODS.fetch(period)
  end

  def range
    if month_period?(period)
      first = Date.strptime(period, "%Y-%m").in_time_zone.beginning_of_month
      return @range ||= first..first.end_of_month
    end

    # This month and this year are whole: tickets already sold for a show
    # later this month are this month's money.
    @range ||= case period
    when "last_month" then (@now - 1.month).beginning_of_month..(@now - 1.month).end_of_month
    when "last_30_days" then (@now - 30.days)..@now
    when "this_year" then @now.beginning_of_year..@now.end_of_year
    when "all_time" then nil
    else @now.beginning_of_month..@now.end_of_month
    end
  end

  # By the day each dollar is for, not the day it moved (Tim, 2026-12-20):
  # a ticket's fee is its show's, whenever it sold.
  def entries
    scope = CocoScoutLedgerEntry.all
    range ? scope.where(applies_on: range.first.to_date..range.last.to_date) : scope
  end

  def by_type(group)
    sums = entries.where(entry_type: CocoScoutLedgerEntry.types_in(group)).group(:entry_type).sum(:amount_cents)
    CocoScoutLedgerEntry.types_in(group).filter_map { |type| [ type, sums[type] ] if sums[type].to_i.nonzero? }
  end

  # What bills earned beyond the cash ledger, each dated to when it was
  # earned: [earned_at, kind ("usage" or "pro"), what, cents].
  #   :unpaid     sent, not yet paid
  #   :owed_back  charged too much, not yet given back (UsageOverbilling)
  #   :credit     credit given back on the bill (less), or credit given
  #               earlier that paid it (more)
  def self.bill_adjustments(give_back: nil)
    give_back ||= UsageOverbilling.all_rows
    kind = ->(bill) { bill.kind == "usage" ? "usage" : "pro" }
    BillingInvoice.earned_unpaid.map { |bill| [ bill.earned_at, kind.call(bill), :unpaid, bill.amount_remaining_cents ] } +
      give_back.filter_map { |row| [ row.invoice.earned_at, "usage", :owed_back, -row.over_cents ] if row.invoice.status == "paid" || !row.duplicate } +
      BillingInvoice.with_credit.filter_map { |bill| [ bill.earned_at, kind.call(bill), :credit, bill.earned_adjustment_cents ] if bill.earned_adjustment_cents.nonzero? }
  end

  def adjustments
    @adjustments ||= self.class.bill_adjustments(give_back: @give_back).select { |at, *| range.nil? || range.cover?(at) }
  end

  def adjustment_cents(kind: nil, what: nil, sign: nil)
    adjustments.select { |_, k, w, cents| (kind.nil? || k == kind) && (what.nil? || w == what) && (sign.nil? || cents.positive? == (sign == :more)) }
               .sum(&:last)
  end

  def unpaid_cents(kind = nil) = adjustment_cents(kind: kind, what: :unpaid)

  # Bills paid outside Stripe for the months the period touches: Amazon,
  # Claude, anything else on the Costs page. Only ones someone has checked.
  def outside_costs
    CompanyExpense.counted_in(range)
  end

  def outside_cost_cents
    @outside_cost_cents ||= outside_costs.sum { |bill| bill.cents_in(range) } + commission_cents + expected_part(:costs_cents)
  end

  # What sales reps earned (Superadmin, Sales), each month whole: a cost in
  # the month it counts in, whenever it is paid. Never in the ledger, which
  # has to match Stripe.
  def commissions
    scope = CommissionEntry.all
    range ? scope.where(month: range.first.to_date.beginning_of_month..range.last.to_date) : scope
  end

  def commission_cents = @commission_cents ||= commissions.sum(:commission_cents)

  # Building and running CocoScout, in its two parts, each vendor a line:
  #   [{ key: :building, name:, lines: [["Anthropic (Claude)", cents], ...], cents: }, { key: :running, ... }]
  # Positive cents; a part with nothing in it is left out.
  def fixed_costs
    @fixed_costs ||= begin
      sums = outside_costs.each_with_object(Hash.new(0)) { |bill, by| by[[ bill.vendor, bill.category ]] += bill.cents_in(range) }.reject { |_, cents| cents.zero? }
      CompanyExpense::PARTS.filter_map do |key, name|
        lines = sums.select { |(_, category), _| CompanyExpense.part_of(category) == key }.sort_by { |_, cents| -cents }
                    .map { |(vendor, category), cents| [ "#{vendor} (#{CompanyExpense.category_label(category).downcase})", cents ] }
        lines += (expected&.costs || []).select { |_, category, _| CompanyExpense.part_of(category) == key }
                                        .map { |vendor, category, cents| [ "#{vendor} (#{CompanyExpense.category_label(category).downcase}), expected", cents ] }
        { key: key, name: name, lines: lines, cents: lines.sum(&:last) } if lines.any?
      end + commission_costs
    end
  end

  def commission_costs
    lines = commissions.joins(:sales_rep).group("sales_reps.name").sum(:commission_cents).reject { |_, cents| cents.zero? }.sort_by { |_, cents| -cents }
    lines.any? ? [ { key: :commission, name: "Sales commission", lines: lines, cents: lines.sum(&:last) } ] : []
  end

  def income_cents = by_type(:income).sum { |_, cents| cents } + adjustment_cents + expected_income_cents

  def expected_income_cents = expected_part(:tickets_cents) + expected_part(:pro_cents) + expected_part(:usage_cents)

  # Stripe's fees for the period, below zero: tied to payments.
  def stripe_costs_cents = by_type(:cost).sum { |_, cents| cents } - expected_part(:stripe_fees_cents)

  # What payments left us: earned, less what went on to Stripe.
  def after_stripe_cents = income_cents + stripe_costs_cents

  # Every cost, below zero: Stripe's fees and building and running.
  def costs_cents = stripe_costs_cents - outside_cost_cents
  def net_cents = income_cents + costs_cents

  # What payments left us for the period, one stream at a time, so each
  # stream's earnings sit beside what Stripe charged to bring them in. Every
  # income and Stripe cost entry lands in exactly one stream, so the streams'
  # nets add up to #after_stripe_cents. Building and running is #fixed_costs.
  #
  #   [{ key:, name:, lines: [[label, cents], ...], net_cents: }, ...]
  def streams
    @streams ||= begin
      income = entries.where(entry_type: CocoScoutLedgerEntry.types_in(:income)).group(:entry_type).sum(:amount_cents)
      processing = processing_cost_by_stream
      tickets = income["ticket_fee"].to_i / TicketPricing::PLATFORM_FEE_CENTS
      list = [
        [ :tickets, "Tickets", [
          [ "50¢ ticket fees#{" (#{ActiveSupport::NumberHelper.number_to_delimited(tickets)} #{'ticket'.pluralize(tickets)})" if tickets.positive?}", income["ticket_fee"] ],
          [ "Card processing buyers paid us", income["ticket_processing"] ],
          [ "Stripe's card processing on tickets", processing[:tickets] ],
          [ "Fees given back on refunds", income["ticket_refund"] ],
          [ "Tickets still to sell for this month's shows, expected", expected&.tickets_cents ]
        ] ],
        [ :courses, "Courses", [
          [ "Course fees (50¢ per registration on Pro, $1.00 on Producer; 10% before December 2026)", income["course_fee"] ],
          [ "Card processing charged on courses", income["course_processing"] ],
          [ "Stripe's card processing on courses", processing[:courses] ],
          [ "Given back on refunds", income["course_refund"] ],
          [ "Paying instructors for Producer organizations ($5 per person per month)", income["instructor_pay_fee"] ]
        ] ],
        [ :contracts, "Contract payments", [
          [ "Card processing passed on to organizations", income["contract_processing"] ],
          [ "Stripe's card processing on them", processing[:contracts] ]
        ] ],
        [ :pro, "Pro plans", [
          [ "Pro bills paid", income["subscription"] ],
          [ "Pro bills sent, not yet paid", unpaid_cents("pro") ],
          [ "Credit given back on Pro bills", adjustment_cents(kind: "pro", what: :credit, sign: :less) ],
          [ "Pro bills paid with credit given earlier", adjustment_cents(kind: "pro", what: :credit, sign: :more) ],
          [ "Pro on this month's bills, still to be sent, expected", expected&.pro_cents ],
          [ "Stripe's processing on those bills", processing[:pro] ]
        ] ],
        [ :usage, "Usage ($5 a staff member, $3 everyone else paid, $5 a bank debit past 2)", [
          [ "Usage bills paid", income["usage"] ],
          [ "Usage bills sent, not yet paid", unpaid_cents("usage") ],
          [ "Charged too much, owed back", adjustment_cents(kind: "usage", what: :owed_back) ],
          [ "Credit given back on usage bills", adjustment_cents(kind: "usage", what: :credit, sign: :less) ],
          [ "Usage bills paid with credit given earlier", adjustment_cents(kind: "usage", what: :credit, sign: :more) ],
          [ "Usage on this month's bills, still to be sent, expected", expected&.usage_cents ],
          [ "Stripe's processing on those bills", processing[:usage] ]
        ] ],
        [ :running, "Stripe's platform fees", stripe_fee_lines + [
          [ "Bank-debit fees on payout runs and top-ups (we absorb them)", entries.where(entry_type: "funding_cost").sum(:amount_cents) ],
          [ "Stripe's processing on other charges", processing[:running] ],
          [ "Other Stripe income", income["other_income"] ],
          [ "Stripe's fees still to come this month, expected", -expected_part(:stripe_fees_cents) ]
        ] ]
      ]
      list.filter_map do |key, name, lines|
        lines = lines.map { |label, cents| [ label, cents.to_i ] }.reject { |_, cents| cents.zero? }
        { key: key, name: name, lines: lines, net_cents: lines.sum(&:last) } if lines.any?
      end
    end
  end

  # Earned, spent and kept, month by month, newest first, from the first
  # month with any money (at least twelve), the current one so far. Each
  # dollar is in the month it's for (applies_on), whenever it moved. Earned
  # counts bills sent and not yet paid; unpaid_cents says how much of it.
  # Spent is in two parts: stripe_cents (fees tied to payments) and
  # fixed_cents (building and running, each bill in the month it's for);
  # after_stripe_cents is what payments left before building and running.
  def self.monthly(months: nil, now: Time.current, give_back: nil)
    first = [ CocoScoutLedgerEntry.minimum(:applies_on), CompanyExpense.confirmed.minimum(:period_month) ].compact.min
    months ||= [ first ? ((now.year * 12 + now.month) - (first.year * 12 + first.month) + 1) : 1, 12 ].max
    from = (now - (months - 1).months).beginning_of_month
    by_month = bill_adjustments(give_back: give_back).group_by { |at, *| at.to_date.beginning_of_month }
    month = Arel.sql("DATE_TRUNC('month', applies_on)::date")
    days = from.to_date..now.to_date.end_of_month
    income = CocoScoutLedgerEntry.where(applies_on: days, entry_type: CocoScoutLedgerEntry.types_in(:income)).group(month).sum(:amount_cents)
    costs = CocoScoutLedgerEntry.where(applies_on: days, entry_type: CocoScoutLedgerEntry.types_in(:cost)).group(month).sum(:amount_cents)
    fees = CocoScoutLedgerEntry.where(applies_on: days, entry_type: "ticket_fee").group(month).sum(:amount_cents)
    outside = CompanyExpense.cents_by_month(CompanyExpense.counted_in(days))
    commissions = CommissionEntry.where(month: from.to_date..now.to_date).group(:month).sum(:commission_cents)
    (0...months).map do |back|
      day = (now - back.months).to_date.beginning_of_month
      adjust = by_month.fetch(day, [])
      unpaid = adjust.select { |_, _, what, _| what == :unpaid }.sum(&:last)
      earned = income[day].to_i + adjust.sum(&:last)
      stripe = -costs[day].to_i
      fixed = outside[day].to_i + commissions[day].to_i
      spent = stripe + fixed
      { month: day, earned_cents: earned, stripe_cents: stripe, after_stripe_cents: earned - stripe, fixed_cents: fixed,
        spent_cents: spent, kept_cents: earned - spent, unpaid_cents: unpaid,
        tickets: fees[day].to_i / TicketPricing::PLATFORM_FEE_CENTS, partial: back.zero? }
    end
  end

  # Who paid CocoScout in the period, most first.
  def by_organization
    income = entries.where(entry_type: CocoScoutLedgerEntry.types_in(:income)).where.not(organization_id: nil)
                    .group(:organization_id).sum(:amount_cents)
    orgs = Organization.where(id: income.keys).index_by(&:id)
    income.sort_by { |_, cents| -cents }.map { |id, cents| [ orgs[id], cents ] }.select(&:first)
  end

  # Stripe's card processing, by the stream that paid it: a ticket order's,
  # a course's, a contract payment's; on a bill, the bill's kind. Below
  # zero: { tickets: -30_609, pro: -120, ... } (Projections reads it too).
  def processing_cost_by_stream
    scope = entries.where(entry_type: "processing_cost")
    direct = scope.where.not(source_type: "StripeBalanceTransaction").group(:source_type).sum(:amount_cents)
    bills = scope.where(source_type: "StripeBalanceTransaction")
                 .joins("JOIN stripe_balance_transactions sbt ON sbt.id = cocoscout_ledger_entries.source_id")
                 .joins("LEFT JOIN billing_invoices bi ON sbt.matched_type = 'BillingInvoice' AND bi.id = sbt.matched_id")
                 .group("bi.kind").sum(:amount_cents)
    stream_of = { "TicketOrder" => :tickets, "TicketPassHolding" => :tickets, "CourseRegistration" => :courses, "ContractPayment" => :contracts }
    totals = Hash.new(0)
    direct.each { |type, cents| totals[stream_of.fetch(type, :running)] += cents }
    bills.each { |kind, cents| totals[kind.nil? ? :running : (kind == "usage" ? :usage : :pro)] += cents }
    totals
  end

  private

  # Stripe's own fees, by what Stripe calls them, with its date ranges
  # dropped so a month's "Connect: Active Accounts" adds up as one line.
  def stripe_fee_lines
    sums = entries.where(entry_type: "stripe_fee").group(:description).sum(:amount_cents)
    named = Hash.new(0)
    sums.each do |description, cents|
      name = description.to_s.gsub(/\s*\([^)]*\)/, "").squish.presence || "Stripe fee"
      named[name.start_with?("Stripe") ? name : "Stripe: #{name}"] += cents
    end
    named.sort_by { |_, cents| cents }.to_a
  end
end
