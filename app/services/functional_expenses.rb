# frozen_string_literal: true

# A nonprofit's statement of functional expenses (1.6): the spending
# already in Books, by what it was for. The full Form 990 and most grant
# applications request it. Nothing is entered twice: every spending
# category has a function, and a shared cost (rent, staff pay) is split by
# a share the organization sets once.
#
#   FunctionalExpenses.new(organization, range).rows
class FunctionalExpenses
  FUNCTIONS = { program: "Program", management: "Management and general", fundraising: "Fundraising" }.freeze
  PROGRAM = { program: 100, management: 0, fundraising: 0 }.freeze
  MANAGEMENT = { program: 0, management: 100, fundraising: 0 }.freeze
  FUNDRAISING = { program: 0, management: 0, fundraising: 100 }.freeze
  # A category's usual function, until the organization sets its own.
  # Anything not named here, an organization's own categories included,
  # is Program: what the organization exists to do.
  USUAL = {
    "insurance" => MANAGEMENT, "professional_services" => MANAGEMENT, "bank_fees" => MANAGEMENT,
    "software" => MANAGEMENT, "other_expenses" => MANAGEMENT, "fundraising_costs" => FUNDRAISING
  }.freeze

  Row = Struct.new(:account, :name, :cents, :program_cents, :management_cents, :fundraising_cents, keyword_init: true) do
    def [](function) = public_send(:"#{function}_cents")
  end

  class Error < StandardError; end

  attr_reader :organization, :range

  def initialize(organization, range, basis: :accrual)
    @organization = organization
    @range = range
    @basis = basis
  end

  # The share of one category, as { program:, management:, fundraising: }.
  def self.split_for(account)
    if account.program_percent
      { program: account.program_percent, management: account.management_percent.to_i, fundraising: account.fundraising_percent.to_i }
    else
      USUAL[account.key.to_s] || PROGRAM
    end
  end

  def self.shared?(account) = split_for(account).values.count(&:positive?) > 1

  # "80% · 15% · 5%"
  def self.split_words(account) = split_for(account).values.map { |percent| "#{percent}%" }.join(" · ")

  def self.categories(organization) = organization.ledger_accounts.active.where(account_type: "expense").order(:code).to_a

  # The organization sets a category's function: three whole percents that add up to 100.
  def self.set!(account, program:, management:, fundraising:)
    shares = [ program, management, fundraising ].map { |value| Integer(value.to_s.strip.delete("%").presence || "0", exception: false) }
    raise Error, "#{account.name}: enter each share as a whole percent." if shares.any?(&:nil?) || shares.any?(&:negative?)
    raise Error, "#{account.name}: the three shares have to add up to 100%. They add up to #{shares.sum}%." unless shares.sum == 100

    account.update!(program_percent: shares[0], management_percent: shares[1], fundraising_percent: shares[2])
  end

  # Spending in the period, by category, split by function. The three
  # parts always add up to the category's total: the cents left by rounding
  # go to the category's largest share.
  def rows
    @rows ||= begin
      sums = BooksBalances.sums(organization, basis: @basis, from: range&.begin, to: range&.end)
      self.class.categories(organization).filter_map do |account|
        cents = sums[account.id].to_i
        next if cents.zero?

        split = self.class.split_for(account)
        parts = split.transform_values { |percent| (cents * percent / 100.0).round }
        largest = split.max_by { |_, percent| percent }.first
        parts[largest] += cents - parts.values.sum
        Row.new(account: account, name: account.name, cents: cents, program_cents: parts[:program],
                management_cents: parts[:management], fundraising_cents: parts[:fundraising])
      end
    end
  end

  def total_cents = rows.sum(&:cents)
  def total(function) = rows.sum { |row| row[function] }

  # 81, for "81%"; nil when nothing was spent.
  def share(function) = total_cents.zero? ? nil : (total(function) * 100.0 / total_cents).round

  # The categories split between functions, for "Shared costs".
  def shared = self.class.categories(organization).select { |account| self.class.shared?(account) }
end
