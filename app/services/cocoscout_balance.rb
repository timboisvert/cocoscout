# frozen_string_literal: true

# Stage G: one balance for all the money CocoScout holds for a theater.
# Tickets, course registrations and contract payments collected online all
# land in the org's cash ledger (OrgCashEntry); payout runs spend that
# balance first, and the theater withdraws the rest whenever it likes.
# Always worked out from the ledger, never stored:
#
#   upcoming  — ticket money for shows that haven't happened (TicketBalance).
#               Not spendable: it refunds the buyers if a show is canceled.
#   settling  — money still reaching Stripe's available balance: ticket money
#               from shows that just happened, and course, contract,
#               membership, or donation money from the last two days.
#   tax set aside — sales tax collected that the organization owes the
#               government (SalesTaxSetAside), kept apart until it marks
#               the period paid. On by default; a setting turns it off.
#   available — everything else in the ledger, less what funded runs still
#               owe their payees and less funding credit (money a run
#               released back, which the next run spends through
#               PayoutFundingCredit, not from here).
#
# Pooling is on for every Pro organization, ticketing or not (Tim,
# 2026-10-25: "incoming payments would all just go into our balance"): the
# balance page is Pro, and every Pro organization can reach it. A non-Pro
# organization (courses only) that has never been Pro keeps the old
# remittance: its course share rides the payout run to its own Stripe account.
# Pooling sticks (organizations.balance_pooled_at): one that leaves Pro keeps
# its one ledger, and LapsedBalanceSweepJob sends its balance to its bank
# each day, since it can no longer open the balance page.
class CocoScoutBalance
  SETTLE_AFTER = TicketBalance::SETTLE_AFTER
  # Card money tied to no show: it settles two days after it was paid, like
  # every sale. Memberships and donations were spendable the moment they
  # were paid until 2026-12-13.
  OTHER_CREDITS = %w[course_registration contract_payment membership_sale donation].freeze

  Summary = Data.define(:upcoming_cents, :settling_cents, :tax_set_aside_cents, :available_cents, :sources) do
    def total_cents
      upcoming_cents + settling_cents + tax_set_aside_cents + available_cents
    end

    def any?
      total_cents.positive? || sources.values.any?(&:positive?)
    end
  end

  def self.pooled?(organization)
    return true if organization.balance_pooled_at.present?
    return false unless organization.feature_available?(:ticketing) || organization.ticketing_profile&.enabled? == true

    # Stamped the first time it's seen pooling, so pooling outlasts the plan.
    organization.update_column(:balance_pooled_at, Time.current) if organization.persisted?
    true
  end

  def self.summary(organization)
    tickets = TicketBalance.summary(organization)
    tax = SalesTaxSetAside.cents(organization)
    return Summary.new(upcoming_cents: tickets.upcoming_cents, settling_cents: tickets.settling_cents, tax_set_aside_cents: tax,
                       available_cents: available_cents(organization), sources: sources(organization)) unless pooled?(organization)

    Summary.new(upcoming_cents: tickets.upcoming_cents,
                settling_cents: tickets.settling_cents + settling_other_cents(organization), tax_set_aside_cents: tax,
                available_cents: available_cents(organization), sources: sources(organization))
  end

  # Spendable now: by a payout run, a refund, or a withdrawal.
  def self.available_cents(organization)
    return [ TicketBalance.available_cents(organization) - SalesTaxSetAside.cents(organization), 0 ].max unless pooled?(organization)

    [ raw_available_cents(organization), 0 ].max
  end

  # The true number, below zero when a dispute or refund took more than was
  # there; a top-up has to cover that too.
  def self.raw_available_cents(organization)
    OrgCashEntry.balance_cents(organization) - OrgCashEntry.committed_cents(organization) -
      held_cents(organization) - PayoutFundingCredit.available_cents(organization)
  end

  def self.shortfall_cents(organization, cents)
    return TicketBalance.shortfall_cents(organization, cents + SalesTaxSetAside.cents(organization)) unless pooled?(organization)

    [ cents - raw_available_cents(organization), 0 ].max
  end

  # In the ledger but not spendable: ticket money waiting on its show or
  # settling, (once the organization pools) course or contract money from
  # the last two days, and sales tax set aside for the government. An
  # organization that doesn't pool keeps its old reach.
  def self.held_cents(organization)
    held = TicketBalance.held_cents(organization) + SalesTaxSetAside.cents(organization)
    held += settling_other_cents(organization) if pooled?(organization)
    held
  end

  def self.settling_other_cents(organization)
    since = SETTLE_AFTER.ago
    credits = OrgCashEntry.where(organization: organization, entry_type: OTHER_CREDITS).where("occurred_at > ?", since).sum(:amount_cents)
    [ credits + settling_refunds(organization, since: since).sum(&:last), 0 ].max
  end

  # Refunds of sales still waiting their two days, as [the sale's time, the
  # refund's cents]: a refund and the sale it undoes settle together, as a
  # ticket refund lands in its sale's bucket (TicketBalance), so it comes
  # out of what's waiting, not out of what's available. A donation's and a
  # course seat's refund post against the sale's own record; a membership's,
  # against its TicketMembershipRefund.
  def self.settling_refunds(organization, since:)
    OrgCashEntry.from("org_cash_entries r")
                .joins("LEFT JOIN ticket_membership_refunds mr ON r.source_type = 'TicketMembershipRefund' AND mr.id = r.source_id")
                .joins(<<~SQL.squish)
                  JOIN org_cash_entries s ON s.organization_id = r.organization_id AND (
                    (r.entry_type = 'donation_refund' AND s.entry_type = 'donation' AND s.source_type = r.source_type AND s.source_id = r.source_id) OR
                    (r.entry_type = 'refund' AND r.source_type = 'CourseRegistration' AND s.entry_type = 'course_registration'
                      AND s.source_type = r.source_type AND s.source_id = r.source_id) OR
                    (r.entry_type = 'membership_refund' AND s.entry_type = 'membership_sale' AND s.source_type = 'TicketMembership'
                      AND s.source_id = mr.ticket_membership_id))
                SQL
                .where("r.organization_id = ? AND s.occurred_at > ?", organization.id, since)
                .pluck("s.occurred_at", "r.amount_cents")
  end

  # A record's own credit while it waits its two days: held, so it isn't in
  # the available balance, but it's there for that record's own refund, as a
  # show's sales are before the show (TicketOrderRefund.reserve!). A donation
  # or a membership refunded the day it was paid is paid from it.
  def self.own_settling_cents(record, entry_type)
    return 0 unless pooled?(record.organization)

    [ OrgCashEntry.where(source: record, entry_type: entry_type).where("occurred_at > ?", SETTLE_AFTER.ago).sum(:amount_cents), 0 ].max
  end

  # Spendable money that's been here more than a year, oldest first: what
  # the 12-month rule sends back to the theater's bank.
  def self.aged_cents(organization, now: Time.current)
    return TicketBalance.aged_cents(organization, now: now) unless pooled?(organization)

    recent = OrgCashEntry.where(organization: organization, entry_type: OTHER_CREDITS + %w[top_up partner_payment_in])
                         .where("occurred_at > ?", now - 1.year).sum(:amount_cents) +
             TicketBalance.recent_settled_cents(organization, since: now - 1.year)
    [ available_cents(organization) - recent, 0 ].max
  end

  # Where the money came from and where it went, for the Balance page.
  def self.sources(organization)
    sums = OrgCashEntry.where(organization: organization).group(:entry_type).sum(:amount_cents)
    # A disputed charge is counted with the money it paid for
    # (TicketDispute): a course's with the courses, a contract payment's
    # with the contracts. An invoice's money is in none of these, so its
    # dispute isn't either.
    disputes = OrgCashEntry.where(organization: organization, entry_type: "ticket_dispute",
                                  source_type: %w[CourseRegistration ContractPayment Invoice]).group(:source_type).sum(:amount_cents)
    course_disputes = disputes.fetch("CourseRegistration", 0)
    {
      tickets: TicketBalance::ENTRY_TYPES.sum { |t| sums.fetch(t, 0) } - disputes.values.sum,
      donations: sums.fetch("donation", 0) + sums.fetch("donation_refund", 0),
      courses: sums.fetch("course_registration", 0) + sums.fetch("refund", 0) + course_disputes,
      contracts: sums.fetch("contract_payment", 0) + sums.fetch("partner_payment_in", 0) + disputes.fetch("ContractPayment", 0),
      added: sums.fetch("top_up", 0) + sums.fetch("funding", 0),
      paid_out: -(sums.fetch("transfer", 0) + sums.fetch("transfer_reversal", 0)) - BalanceWithdrawal.where(organization_id: organization.id).not_failed.sum(:amount_cents),
      withdrawn: BalanceWithdrawal.where(organization_id: organization.id).not_failed.sum(:amount_cents)
    }
  end
end
