# frozen_string_literal: true

# Whose money is still settling in Stripe, day by day. Stripe's pending
# balance is one number; most of it is the organizations' (their tickets and
# courses), a little is CocoScout's (its fees on them), and some is nobody's
# yet (a bank debit that can still bounce). What CocoScout can move has to
# know the difference, since what Stripe calls available must cover
# everything the organizations have that isn't in here.
#
# Read from the imported Stripe lines that haven't become available, each
# tied to the record that caused it (StripeTransactionMatcher). When a line
# could be read two ways, the reading that leaves CocoScout less to move
# wins.
class StripeSettling
  # One day's money: what Stripe will make available then, and of it what's
  # the organizations', what's waiting (nobody's until it lands), and ours.
  Day = Data.define(:on, :cents, :orgs_cents, :waiting_cents) do
    def ours_cents = cents - orgs_cents - waiting_cents
    def to_detail = { "on" => on&.iso8601, "cents" => cents, "orgs_cents" => orgs_cents, "waiting_cents" => waiting_cents }
  end

  # What else one checkout's charge paid for, besides the record its line is
  # tied to.
  PURCHASED = %i[ticket_orders ticket_pass_holdings ticket_memberships ticket_subscriptions ticket_donations].freeze

  def self.days
    StripeBalanceTransaction.where(status: "pending", currency: "usd").includes(:matched).group_by(&:available_on).map do |on, lines|
      shares = lines.map { |line| [ line, share(line) ] }
      Day.new(on: on, cents: lines.sum(&:net_cents),
              orgs_cents: shares.sum { |_, (whose, cents)| whose == :orgs ? cents : 0 },
              waiting_cents: shares.sum { |_, (whose, cents)| whose == :waiting ? cents : 0 })
    end.sort_by { |day| day.on || Date.new(9999) }
  end

  # The days a check kept (PlatformReconciliationCheck), or nil when it was
  # run before they were kept.
  def self.from_check(check)
    check&.details&.dig("settling")&.map do |row|
      Day.new(on: row["on"] && Date.iso8601(row["on"]), cents: row["cents"].to_i, orgs_cents: row["orgs_cents"].to_i, waiting_cents: row["waiting_cents"].to_i)
    end
  end

  def self.share(line)
    record = line.matched
    return [ :ours, 0 ] if record.nil?
    return [ :waiting, line.net_cents ] if waiting?(record)

    entries = OrgCashEntry.where(source: sources(record))
    # Money on its way out (a refund, a transfer): all of it the
    # organizations', so what they have in the available balance isn't
    # understated.
    return [ :orgs, entries.exists? ? line.net_cents : 0 ] if line.net_cents.negative?

    # Never more than what's landing: Stripe's fee on a debit the
    # organization was credited in full for is ours to leave there.
    [ :orgs, [ entries.where(amount_cents: 1..).sum(:amount_cents), line.net_cents ].min ]
  end

  # A bank debit no balance has taken yet (PlatformReconciliationCheck.in_transit).
  def self.waiting?(record)
    case record
    when PayoutBatch then record.status == "funding"
    when BalanceTopUp then record.status == "pending"
    when BillingInvoice then record.status.in?(%w[draft open])
    else false
    end
  end

  def self.sources(record)
    purchase = record.try(:ticket_purchase)
    purchase ? PURCHASED.flat_map { |name| purchase.public_send(name).to_a } | [ record ] : record
  end

  private_class_method :share, :waiting?, :sources
end
