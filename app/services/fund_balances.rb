# frozen_string_literal: true

# What each fund holds (Money → Books → Funds), from the books themselves:
# the income lines that carry a fund, less the spending lines that do.
# General is everything else, so the funds always add up to the
# organization's net assets: what it has, less what it owes.
#
#   balances = FundBalances.new(organization)
#   balances.rows                        # General first, then each fund
#   balances.without_restrictions_cents  # General's balance
#   balances.with_restrictions_cents     # every other fund's, together
#   balances.balance_of(fund)            # for "a fund can't be spent below $0.00"
class FundBalances
  Row = Struct.new(:fund, :name, :description, :kind_words, :in_cents, :out_cents, :balance_cents, keyword_init: true) do
    def general? = fund.nil?
  end

  attr_reader :organization, :as_of

  def initialize(organization, as_of: Date.current)
    @organization = organization
    @as_of = as_of
  end

  # The organization's own year (NonprofitStatus), for "this year".
  def year = @year ||= organization.nonprofit_status.year_containing(as_of)

  def funds = @funds ||= organization.funds.by_name.to_a

  def rows
    @rows ||= begin
      restricted = funds.filter_map do |fund|
        row = Row.new(fund: fund, name: fund.name, description: fund.description_words, kind_words: fund.kind_words,
                      in_cents: this_year.dig(fund.id, "income").to_i, out_cents: this_year.dig(fund.id, "expense").to_i,
                      balance_cents: balance_of(fund))
        # A fund put away with nothing in it is out of the list.
        row unless fund.archived? && row.balance_cents.zero? && row.in_cents.zero? && row.out_cents.zero?
      end
      general = Row.new(fund: nil, name: Fund::GENERAL, description: "Everything not given for a purpose", kind_words: "Without restrictions",
                        in_cents: general_year("income"), out_cents: general_year("expense"), balance_cents: without_restrictions_cents)
      [ general ] + restricted
    end
  end

  def balance_of(fund)
    all_time.dig(fund.id, "income").to_i - all_time.dig(fund.id, "expense").to_i
  end

  def with_restrictions_cents = funds.sum { |fund| balance_of(fund) }
  def without_restrictions_cents = net_assets_cents - with_restrictions_cents

  # What the organization has, less what it owes. Every entry balances, so
  # that is the other side: owner's money and everything earned less
  # everything spent, to the day.
  def net_assets_cents
    @net_assets_cents ||= -lines.where(ledger_accounts: { account_type: %w[equity income expense] }).sum(:amount_cents)
  end

  private

  def lines
    JournalLine.where(organization_id: organization.id).joins(:ledger_account, :journal_entry)
               .where(journal_entries: { entry_date: ..as_of })
  end

  # { fund_id => { "income" => cents in, "expense" => cents out } }, with
  # General's under nil. Income is a credit, so its sign is turned.
  def grouped(scope)
    scope.where(ledger_accounts: { account_type: %w[income expense] })
         .group(:fund_id, "ledger_accounts.account_type").sum(:amount_cents)
         .each_with_object({}) do |((fund_id, type), cents), sums|
      (sums[fund_id] ||= {})[type] = type == "income" ? -cents : cents
    end
  end

  def all_time = @all_time ||= grouped(lines)
  def this_year = @this_year ||= grouped(lines.where(journal_entries: { entry_date: year.begin.. }))

  # General's year: every line no fund of this organization names.
  def general_year(type)
    known = funds.map(&:id)
    this_year.sum { |fund_id, sums| known.include?(fund_id) ? 0 : sums[type].to_i }
  end
end
