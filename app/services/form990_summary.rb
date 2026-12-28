# frozen_string_literal: true

# A nonprofit's year, laid out in the order of the IRS's Form 990-EZ
# (1.6): which return the year's receipts point to, and the numbers for
# Part I (revenue, expenses, and net assets), Part II (balance sheets), and
# Part III (program service expenses). Everything is read from Books;
# nothing is filed from here. The accountant files the return.
#
#   summary = Form990Summary.new(organization)        # the year today is in
#   summary.form            # => :ez
#   summary.part(:one)      # => [Line...]
class Form990Summary
  # The IRS's limits: gross receipts normally $50,000 or less may file the
  # 990-N; under $200,000 with total assets under $500,000, the 990-EZ.
  POSTCARD_CENTS = 50_000_00
  EZ_RECEIPTS_CENTS = 200_000_00
  EZ_ASSETS_CENTS = 500_000_00
  FORMS = { n: "Form 990-N", ez: "Form 990-EZ", full: "Form 990" }.freeze
  PARTS = {
    one: "Revenue, expenses, and net assets (Part I)",
    two: "Balance sheets (Part II)",
    three: "Program service expenses (Part III)"
  }.freeze

  # number: the form's line ("7a"); cents: nil for a heading; start_cents:
  # the beginning-of-year column of Part II.
  Line = Data.define(:number, :label, :cents, :start_cents, :total, :note) do
    def initialize(number:, label:, cents:, start_cents: nil, total: false, note: nil) = super
  end

  CONTRIBUTIONS = %w[sponsorship_income donation_income grant_income fundraising_income in_kind_income].freeze
  PROGRAM_REVENUE = %w[ticket_income product_income unused_pass_income course_income contract_income].freeze
  DUES = %w[membership_income].freeze
  INVENTORY_SALES = %w[bar_income merchandise_income].freeze
  COST_OF_GOODS = %w[bar_purchases merchandise_purchases].freeze
  SALARIES = %w[staff_pay].freeze
  CONTRACTORS = %w[performer_pay instructor_pay contractor_pay professional_services].freeze
  OCCUPANCY = %w[venue utilities repairs].freeze

  attr_reader :organization, :range

  def initialize(organization, year: nil)
    @organization = organization
    @status = organization.nonprofit_status
    @range = year || @status.year_containing(Date.current)
  end

  # The years there are books for, newest first, for the year list.
  def self.years(organization)
    status = organization.nonprofit_status
    first = status.year_containing(organization.created_at.to_date)
    year = status.year_containing(Date.current)
    list = []
    while year.begin >= first.begin
      list << year
      year = status.year_containing(year.begin - 1)
    end
    list
  end

  # "2026-07", the year's first month: what a link carries.
  def self.key(range) = range.begin.strftime("%Y-%m")

  def self.year_from(organization, key)
    years(organization).find { |range| self.key(range) == key.to_s } || organization.nonprofit_status.year_containing(Date.current)
  end

  def key = self.class.key(range)
  def year_name = @status.year_name(range)
  def over? = range.end < Date.current
  def through = [ range.end, Date.current ].min

  # When the return is due: the 15th day of the fifth month after the year ends.
  def due_on
    fifth = range.end.next_month(5)
    Date.new(fifth.year, fifth.month, 15)
  end

  # Everything that came in, with nothing taken off: what the IRS's limits read.
  def gross_receipts_cents = @gross_receipts_cents ||= accounts_of("income").sum { |account| -year_sums[account.id].to_i }

  def total_assets_cents = @total_assets_cents ||= accounts_of("asset").sum { |account| end_sums[account.id].to_i }

  def form
    if gross_receipts_cents <= POSTCARD_CENTS then :n
    elsif gross_receipts_cents < EZ_RECEIPTS_CENTS && total_assets_cents < EZ_ASSETS_CENTS then :ez
    else :full
    end
  end

  def form_name = FORMS.fetch(form)

  # The three forms with their limits, for the list that marks one.
  def choices
    [ [ :n, "Form 990-N, the e-Postcard", "$50,000 or less" ], [ :ez, "Form 990-EZ", "under $200,000" ], [ :full, "Form 990", "$200,000 or more" ] ]
  end

  def part(which)
    case which.to_sym
    when :one then part_one
    when :two then part_two
    when :three then part_three
    end
  end

  # Part I, lines 1 to 21.
  def part_one
    contributions = income(CONTRIBUTIONS)
    program = income(PROGRAM_REVENUE)
    dues = income(DUES)
    sales = income(INVENTORY_SALES)
    goods = spending(COST_OF_GOODS)
    other_revenue = gross_receipts_cents - contributions - program - dues - sales
    revenue = contributions + program + dues + (sales - goods) + other_revenue
    salaries = spending(SALARIES)
    contractors = spending(CONTRACTORS)
    occupancy = spending(OCCUPANCY)
    all_spending = accounts_of("expense").sum { |account| year_sums[account.id].to_i }
    other_expenses = all_spending - goods - salaries - contractors - occupancy
    expenses = salaries + contractors + occupancy + other_expenses
    excess = revenue - expenses
    in_kind = income(%w[in_kind_income])
    [
      Line.new(number: "1", label: "Contributions, gifts, grants, and similar amounts received", cents: contributions,
               note: (in_kind.positive? ? "Includes #{dollars(in_kind)} of donated goods and services. The form leaves donated services out." : nil)),
      Line.new(number: "2", label: "Program service revenue", cents: program, note: "Tickets, courses, and contracts"),
      Line.new(number: "3", label: "Membership dues and assessments", cents: dues),
      Line.new(number: "4", label: "Investment income", cents: 0),
      Line.new(number: "7a", label: "Gross sales of inventory", cents: sales, note: "Bar and merchandise"),
      Line.new(number: "7b", label: "Less: cost of goods sold", cents: goods),
      Line.new(number: "7c", label: "Gross profit from sales of inventory", cents: sales - goods),
      Line.new(number: "8", label: "Other revenue", cents: other_revenue),
      Line.new(number: "9", label: "Total revenue", cents: revenue, total: true),
      Line.new(number: "10", label: "Grants and similar amounts paid", cents: 0),
      Line.new(number: "11", label: "Benefits paid to or for members", cents: 0),
      Line.new(number: "12", label: "Salaries, other compensation, and employee benefits", cents: salaries, note: "Staff pay"),
      Line.new(number: "13", label: "Professional fees and other payments to independent contractors", cents: contractors,
               note: "Performers, instructors, contractors, accounting, and legal"),
      Line.new(number: "14", label: "Occupancy, rent, utilities, and maintenance", cents: occupancy),
      Line.new(number: "15", label: "Printing, publications, postage, and shipping", cents: 0),
      Line.new(number: "16", label: "Other expenses", cents: other_expenses, note: "Every other spending category"),
      Line.new(number: "17", label: "Total expenses", cents: expenses, total: true),
      Line.new(number: "18", label: "Excess or (deficit) for the year", cents: excess, total: true),
      Line.new(number: "19", label: "Net assets at the beginning of the year", cents: net_assets(start_sums)),
      Line.new(number: "20", label: "Other changes in net assets", cents: net_assets(end_sums) - net_assets(start_sums) - excess),
      Line.new(number: "21", label: "Net assets at the end of the year", cents: net_assets(end_sums), total: true)
    ]
  end

  # Part II, lines 22 to 27: the beginning of the year beside its end.
  def part_two
    cash = accounts_of("asset").select { |account| account.key.in?(BooksStatements::CASH_ACCOUNTS) }
    other = accounts_of("asset") - cash
    both = ->(accounts, sign = 1) { [ start_sums, end_sums ].map { |sums| sign * accounts.sum { |account| sums[account.id].to_i } } }
    cash_start, cash_end = both.call(cash)
    other_start, other_end = both.call(other)
    owed_start, owed_end = both.call(accounts_of("liability"), -1)
    [
      Line.new(number: "22", label: "Cash, savings, and investments", start_cents: cash_start, cents: cash_end),
      Line.new(number: "23", label: "Land and buildings", start_cents: 0, cents: 0),
      Line.new(number: "24", label: "Other assets", start_cents: other_start, cents: other_end, note: "Money owed to you, advances, and anything else you have"),
      Line.new(number: "25", label: "Total assets", start_cents: cash_start + other_start, cents: cash_end + other_end, total: true),
      Line.new(number: "26", label: "Total liabilities", start_cents: owed_start, cents: owed_end),
      Line.new(number: "27", label: "Net assets or fund balances", start_cents: cash_start + other_start - owed_start, cents: cash_end + other_end - owed_end, total: true)
    ]
  end

  # Part III, line 32: the program share of each spending category
  # (FunctionalExpenses). What each program accomplished is the
  # organization's to write.
  def part_three
    functional = FunctionalExpenses.new(organization, range.begin..through)
    functional.rows.select { |row| row.program_cents.nonzero? }.map { |row| Line.new(number: nil, label: row.name, cents: row.program_cents) } +
      [ Line.new(number: "32", label: "Total program service expenses", cents: functional.total(:program), total: true) ]
  end

  private

  def accounts = @accounts ||= organization.ledger_accounts.to_a
  def accounts_of(type) = accounts.select { |account| account.account_type == type }
  def year_sums = @year_sums ||= BooksBalances.sums(organization, from: range.begin, to: through)
  def end_sums = @end_sums ||= BooksBalances.sums(organization, to: through)
  def start_sums = @start_sums ||= BooksBalances.sums(organization, to: range.begin - 1)

  def keyed(keys) = accounts.select { |account| account.key.in?(keys) }
  def income(keys) = keyed(keys).sum { |account| -year_sums[account.id].to_i }
  def spending(keys) = keyed(keys).sum { |account| year_sums[account.id].to_i }

  # What the organization has, less what it owes, on a day.
  def net_assets(sums)
    accounts_of("asset").sum { |account| sums[account.id].to_i } + accounts_of("liability").sum { |account| sums[account.id].to_i }
  end

  def dollars(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
end
