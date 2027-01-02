# frozen_string_literal: true

# An organization's sales tax returns (Tim, 2026-11-28), worked out from
# what it entered about each tax (SalesTaxSchedule) and what was collected:
#
#   taxes      each tax it collects, by its name on receipts, with where it
#              is paid when that has been entered
#   to_file    returns whose period has ended and that aren't marked paid,
#              oldest due date first
#   upcoming   the return for each tax's current period, not open yet
#   find       one return, for its walk-through
#   months_of  a year, month by month, for the table on the Sales tax page
#
# A return is one tax for one period: a month, a quarter, or a year, by how
# often the organization said it files (a month when nothing is entered,
# and then it has no due date). What it adds up:
#
#   the tax lines under that name   tickets, products, classes, and passes
#                                   CocoScout sold (TicketTaxReport), by the
#                                   day sold or the day of the show, as entered
#   the same tax on memberships     on a line of its own (1.7), by the day
#                                   each was paid
#   the register's sales tax        on settled days (RegisterSalesTax), in the
#                                   return of the one schedule that includes
#                                   the register, else a tax of its own
#   tax on tickets other sites sold where the organization owes it
#                                   (OutsideTicketTax): it is carved out at
#                                   the ticket tax rate, so it joins that tax
#
# A return is paid once the organization marked it paid: a SalesTaxRemittance
# covering its period for each of its rates. Nothing here decides which
# taxes apply or where they go.
class SalesTaxReturns
  REGISTER = SalesTaxSchedule::REGISTER_NAME

  # One row of a return: a rate of the tax, a register, or an outside seller.
  Line = Data.define(:kind, :label, :rate_bps, :sales_cents, :exempt_cents, :collected_cents, :refunded_cents, :note) do
    def taxable_cents = sales_cents - exempt_cents
    def to_pay_cents = collected_cents + refunded_cents
    def tax? = kind == :tax
    # A line with a rate of its own, which a payment is marked against: a
    # tax's rate, and the same tax on memberships.
    def rated? = kind.in?(%i[tax memberships])
    def activity? = !sales_cents.zero? || !collected_cents.zero? || !refunded_cents.zero?
  end

  Tax = Data.define(:name, :schedule, :rate_labels, :collected_on) do
    def scheduled? = schedule.present?
    def register_only? = name == SalesTaxSchedule::REGISTER_NAME
    def frequency = schedule&.frequency || "monthly"
    def basis = schedule&.basis || "sale"

    # "Sales tax, 10.25%"
    def title = rate_labels.any? ? "#{name}, #{rate_labels.to_sentence}" : name
  end

  Return = Data.define(:tax, :period, :lines, :remittances, :cash_cents, :today) do
    def tax_name = tax.name
    def schedule = tax.schedule
    def agency_name = schedule&.agency_name
    def period_start = period.from
    def period_end = period.to
    def period_label = period.label
    def period_key = period.key

    # nil until the organization has entered when this tax is due.
    def due_on = schedule&.due_on(period.to)

    def sales_cents = lines.sum(&:sales_cents)
    def exempt_cents = lines.sum(&:exempt_cents)
    def taxable_cents = lines.sum(&:taxable_cents)
    def collected_cents = lines.sum(&:collected_cents)
    def refunded_cents = lines.sum(&:refunded_cents)
    def to_pay_cents = lines.sum(&:to_pay_cents)
    def activity? = lines.any?(&:activity?)

    # Marked paid: a payment covers the period, for each rate with tax to pay.
    def paid?
      return false if remittances.empty?

      lines.select(&:rated?).all? { |line| line.to_pay_cents.zero? || remittances.any? { |paid| paid.rate_bps == line.rate_bps } }
    end

    def state
      if paid? then :paid
      elsif period.to >= today then :upcoming
      elsif due_on && due_on < today then :late
      else :open
      end
    end

    def late? = state == :late
    def upcoming? = state == :upcoming
    def days_until_due = due_on && (due_on - today).to_i

    # What was recorded when it was marked paid.
    def paid_cents = remittances.sum(&:amount_cents)
    def paid_on = remittances.map(&:paid_on).max
    def reference = remittances.filter_map { |paid| paid.reference.presence }.uniq.to_sentence.presence

    # The payments made for exactly this return (what undoing it takes back).
    def own_remittances = remittances.select { |paid| paid.period_start == period.from && paid.period_end == period.to }
  end

  attr_reader :today

  def initialize(organization, today: Date.current)
    @organization = organization
    @today = today.to_date
    @reports = {}
    @built = {}
  end

  def any_tax? = taxes.any?

  def taxes
    @taxes ||= begin
      names = (line_types.keys + rate_labels.keys + schedules.keys - [ REGISTER ]).uniq.sort
      list = names.map { |name| Tax.new(name: name, schedule: schedules[name], rate_labels: rate_labels[name] || [], collected_on: collected_on(name)) }
      list << Tax.new(name: REGISTER, schedule: schedules[REGISTER], rate_labels: [], collected_on: [ "what your register sells" ]) if register_on_its_own?
      list
    end
  end

  def tax(name) = taxes.find { |tax| tax.name == name.to_s }

  # Every return with something in it, plus each entered tax's current period.
  def all
    @all ||= taxes.flat_map { |tax| returns_for(tax) }
  end

  def to_file
    all.select { |r| r.period_end < today && !r.paid? }.sort_by { |r| [ r.due_on || r.period_end, r.period_start, r.tax_name ] }
  end

  def upcoming
    all.select(&:upcoming?).sort_by { |r| [ r.due_on || r.period_end, r.tax_name ] }
  end

  # One return, by its tax's name and its period's key ("2026-10"). nil when
  # the name isn't one of this organization's taxes, the key isn't one of
  # that tax's periods, or there is nothing in it.
  def find(tax_name, period_key)
    tax = tax(tax_name) or return nil
    period = SalesTaxPeriod.parse(period_key, tax.frequency) or return nil
    return nil if period.from > today

    found = build(tax, period)
    found.activity? || found.remittances.any? ? found : nil
  end

  # The return after this one, for "After this one" on its walk-through.
  def following(the_return)
    period = the_return.period.following
    period.from > today ? nil : build(the_return.tax, period)
  end

  # A year for the page's table, newest month first, months with nothing
  # left out: [[first of the month, [[tax, lines, the return it is part of], …]], …].
  # The lines are counted by the basis asked for; the return goes by its
  # own tax's.
  def months_of(year, basis: "sale")
    last = [ Date.new(year, 12, 1), today.beginning_of_month ].min
    months = []
    month = Date.new(year, 1, 1)
    while month <= last
      months << month
      month = month.next_month
    end
    months.reverse.filter_map do |first|
      period = SalesTaxPeriod.containing(first)
      rows = taxes.filter_map do |tax|
        lines = lines_for(tax, period, basis)
        next if lines.none?(&:activity?)

        [ tax, lines, build(tax, SalesTaxPeriod.containing(first, tax.frequency)) ]
      end
      [ first, rows ] if rows.any?
    end
  end

  # The first year with anything taxed, for the page's year filter.
  def first_year = first_day.year

  # Tax collected in cash at the door in a month, across every tax: it is in
  # the cash box already, so it is never set aside.
  def cash_cents_in(year, basis: "sale")
    report(basis).cash_tax_cents_by_month.sum { |(month, _name), cents| month.year == year ? cents : 0 }
  end

  private

  def returns_for(tax)
    months = activity_months(tax)
    periods = months.map { |month| SalesTaxPeriod.containing(month, tax.frequency) }
    periods << SalesTaxPeriod.containing(today, tax.frequency) if tax.scheduled?
    periods.uniq.select { |period| period.from <= today }.sort_by(&:from).filter_map do |period|
      found = build(tax, period)
      found if found.activity? || (tax.scheduled? && period.cover?(today))
    end
  end

  def build(tax, period)
    @built[[ tax.name, period.from, period.to ]] ||= begin
      paid = remittances.fetch(tax.name, []).select { |r| r.period_start <= period.from && r.period_end >= period.to }
      cash = period.months.sum { |month| report(tax.basis).cash_tax_cents_by_month[[ month, tax.name ]] }
      Return.new(tax: tax, period: period, lines: lines_for(tax, period, tax.basis), remittances: paid, cash_cents: cash, today: today)
    end
  end

  def lines_for(tax, period, basis)
    months = period.months
    lines = months.flat_map { |month| report(basis).rows_by_month[month] || [] }.select { |row| row.name == tax.name }
                  .group_by { |row| [ row.rate_bps, row.jurisdiction.to_s ] }.sort.map do |(rate, jurisdiction), rows|
      label = [ "#{tax.name} #{rows.first.rate_label}", jurisdiction.presence ].compact.join(", ")
      Line.new(kind: :tax, label: label, rate_bps: rate, sales_cents: rows.sum(&:gross_cents), exempt_cents: rows.sum(&:exempt_cents),
               collected_cents: rows.sum(&:collected_cents), refunded_cents: rows.sum(&:refunded_cents), note: nil)
    end
    # Tax on memberships (1.7) is the same tax, on a line of its own.
    lines += months.flat_map { |month| membership_report(basis).rows_by_month[month] || [] }.select { |row| row.name == tax.name }
                   .group_by(&:rate_bps).sort.map do |rate, rows|
      Line.new(kind: :memberships, label: "#{tax.name} #{rows.first.rate_label} on memberships", rate_bps: rate, sales_cents: rows.sum(&:gross_cents),
               exempt_cents: rows.sum(&:exempt_cents), collected_cents: rows.sum(&:collected_cents), refunded_cents: rows.sum(&:refunded_cents), note: nil)
    end
    if tax.name == register_tax_name
      lines += months.flat_map { |month| register_rows[month] || [] }.group_by(&:name).sort.map do |name, rows|
        days = rows.sum(&:days)
        Line.new(kind: :register, label: "Your register: #{name}", rate_bps: nil, sales_cents: rows.sum(&:sales_cents), exempt_cents: 0,
                 collected_cents: rows.sum(&:tax_cents), refunded_cents: 0, note: "#{days} settled #{days == 1 ? 'day' : 'days'}")
      end
    end
    if tax.name == outside_tax_name
      lines += months.flat_map { |month| outside_rows[month] || [] }.group_by(&:source).sort_by { |source, _| source.name }.map do |source, rows|
        shows = rows.sum(&:shows)
        tax_cents = rows.sum(&:tax_cents)
        # What arrived had the tax inside it: the sales are the rest.
        Line.new(kind: :outside, label: "Tickets #{source.name} sold", rate_bps: nil, sales_cents: rows.sum(&:sales_cents) - tax_cents, exempt_cents: 0,
                 collected_cents: tax_cents, refunded_cents: 0, note: "#{shows} #{shows == 1 ? 'show' : 'shows'}")
      end
    end
    lines
  end

  # The months in which this tax has anything, by its own basis.
  def activity_months(tax)
    months = report(tax.basis).rows_by_month.select { |_, rows| rows.any? { |row| row.name == tax.name } }.keys
    months += membership_report(tax.basis).rows_by_month.select { |_, rows| rows.any? { |row| row.name == tax.name } }.keys
    months += register_rows.keys if tax.name == register_tax_name
    months += outside_rows.keys if tax.name == outside_tax_name
    months.uniq
  end

  def schedules
    @schedules ||= @organization.sales_tax_schedules.index_by(&:tax_name)
  end

  # { tax name => [the payments marked for it] }
  def remittances
    @remittances ||= @organization.sales_tax_remittances.order(:period_start, :id).group_by(&:tax_name)
  end

  # { tax name => ["Ticket", "CourseRegistration", …] }: everything a tax of
  # that name was ever collected on.
  def line_types
    @line_types ||= TaxLine.where(organization_id: @organization.id, remitter: "organization").distinct.pluck(:name, :taxable_type)
                           .group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
  end

  # { tax name => ["10.25%"] }: the rates the organization charges today.
  def rate_labels
    @rate_labels ||= @organization.tax_rules.flat_map { |rule| rule.tax_rates.current.to_a }.uniq
                                  .group_by(&:name).transform_values { |rates| rates.map(&:percent_label).uniq }
  end

  # What the tax is collected on, in words, for its card.
  def collected_on(name)
    kinds = @organization.tax_rules.select { |rule| rule.tax_rates.current.any? { |rate| rate.name == name } }.map(&:money_kind)
    types = line_types[name] || []
    words = []
    words << "tickets" if kinds.include?("tickets") || types.intersect?(%w[Ticket TicketOrderItem TicketPassHolding])
    words << "classes" if kinds.include?("courses") || types.include?("CourseRegistration")
    words << "memberships" if types.include?("TicketMembership")
    words << "what your register sells" if name == register_tax_name
    words << "tickets other sites sold" if name == outside_tax_name && outside_rows.any?
    words
  end

  # The register's sales tax joins the one schedule that includes it; with
  # none, it is a tax of its own once a register has brought any in.
  def register_tax_name
    return @register_tax_name if defined?(@register_tax_name)

    @register_tax_name = schedules.values.find(&:includes_register?)&.tax_name || (register_rows.any? ? REGISTER : nil)
  end

  def register_on_its_own? = register_tax_name == REGISTER || schedules.key?(REGISTER)

  # Tax on tickets other sites sold is carved out at the ticket tax rate, so
  # it belongs to that rate's tax.
  def outside_tax_name
    return @outside_tax_name if defined?(@outside_tax_name)

    rule = @organization.tax_rules.find { |r| r.money_kind == "tickets" && r.scope_type.nil? }
    @outside_tax_name = rule&.tax_rates&.current&.order(:id)&.first&.name
  end

  def report(basis)
    @reports[basis] ||= TicketTaxReport.new(@organization, from: first_day, to: last_day, basis: basis, kind: "all", memberships: false)
  end

  def membership_report(basis)
    (@membership_reports ||= {})[basis] ||= TicketTaxReport.new(@organization, from: first_day, to: last_day, basis: basis, kind: "memberships")
  end

  def register_rows
    @register_rows ||= RegisterSalesTax.rows_by_month(@organization, from: first_day, to: last_day)
  end

  def outside_rows
    @outside_rows ||= OutsideTicketTax.rows_by_month(@organization, from: first_day, to: last_day)
  end

  # The first day anything was taxed, by sale or by show, at a register, or
  # by another site; this year's first day when nothing has been.
  def first_day
    @first_day ||= begin
      lines = TaxLine.where(organization_id: @organization.id, remitter: "organization")
      outside = TicketSalesLine.joins(:ticket_source, show_financials: :show)
                               .where(ticket_sources: { organization_id: @organization.id, tax_handling: "we_owe" })
                               .minimum("shows.date_and_time")
      [ lines.minimum(:sale_date), lines.minimum(:event_date), RegisterSalesTax.posted(@organization).minimum(:business_date),
        outside&.to_date, today.beginning_of_year ].compact.min
    end
  end

  def last_day = today.end_of_year
end
