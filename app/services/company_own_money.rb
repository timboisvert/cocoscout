# frozen_string_literal: true

# How much of the money in Stripe is CocoScout's own, for superadmin Finances
# (Tim, 2026-12-27: "how much actually belongs to CocoScout itself. Not
# talking about money for organizations. But CocoScout's share itself").
#
# It works out no money of its own. Each figure is one the page already had:
#
#   ours in Stripe        CocoScoutMoneyNow, the sum of CocoScout's ledger
#   the organizations'    the daily check's held_for_orgs_cents
#   free to withdraw      StripeCanMove's Can move
#   settling, fees        StripeCanMove's arriving, StripeFeesToCome
#   in our bank           the balance Tim entered (CompanyBank), with the
#                         withdrawals still on their way to it
#   owed to us            bills sent and not paid yet
#
# What ours is made of is listed part by part. Whatever the named parts
# leave over is held for a reason on Can move's own lines (a refund or a
# dispute Stripe hasn't taken yet, money our records can't explain), so it
# is one line that points there. When the parts come to more than is ours,
# nothing is free and over_cents says by how much.
class CompanyOwnMoney
  Part = Data.define(:key, :label, :detail, :cents)

  # money: CocoScoutMoneyNow. must: BankMustMove, for the bank Tim entered.
  def initialize(money:, must:)
    @money = money
    @must = must
  end

  def check = @money.check
  def as_of = check&.checked_at

  # The sum of CocoScout's ledger: below zero when Stripe holds less than
  # the organizations' balances add up to.
  def ours_cents = @money.ours_in_stripe_cents
  def short? = ours_cents.negative?
  def short_cents = @money.short_cents

  def organizations_cents = check&.held_for_orgs_cents.to_i

  # Everything our records say is in Stripe: ours and theirs.
  def in_stripe_cents = [ ours_cents, 0 ].max + organizations_cents

  # Ours as a share of it, for the bar: a whole number, never 0 while
  # anything is ours and never 100 while anything is theirs.
  def ours_percent
    return 0 unless ours_cents.positive? && in_stripe_cents.positive?
    return 100 if organizations_cents <= 0

    (ours_cents * 100.0 / in_stripe_cents).round.clamp(1, 99)
  end

  # Stripe's own balance at the check disagrees with what our records add up to.
  def differs? = check.present? && !check.difference_cents.to_i.zero?

  # What ours is made of, largest claim last. Empty until Stripe has said
  # what's available, and while nothing is ours.
  def parts
    @parts ||= known? ? [ free, settling, fees, credit, give_back, held ].compact.reject { |part| part.cents.zero? && part.key != :free } : []
  end

  def known? = can.known? && ours_cents.positive?

  # The named parts add up to more than is ours: that much has to come in
  # before anything is free.
  def over_cents
    known? ? [ claims_cents - ours_cents, 0 ].max : 0
  end

  # Each part's share of ours, for the bar. Nil when the parts don't fit.
  def part_percents
    return nil unless known? && over_cents.zero?

    parts.to_h { |part| [ part.key, (part.cents * 100.0 / ours_cents).round(1) ] }
  end

  # -- Everything that is CocoScout's, wherever it is.

  def bank = @must.bank
  def bank_known? = !bank.balance_cents.nil?

  # What's in the bank, with the withdrawals that hadn't reached it when its
  # balance was entered.
  def bank_cents = (bank.balance_cents + @must.on_the_way_cents if bank_known?)
  def on_the_way_cents = bank_known? ? @must.on_the_way_cents : 0

  def owed_cents = @money.unpaid_cents

  # Ours in Stripe, in the bank, and owed to us. Without the bank's balance
  # it is the other two, and bank_known? says so.
  def total_cents = ours_cents + bank_cents.to_i + owed_cents

  private

  def can = @money.can_move

  def free_cents = [ can.cents.to_i, ours_cents ].min

  def claims_cents = can.arriving_cents + can.fees.cents + @money.unused_credit_cents + @money.owed_back_paid_cents

  def free
    Part.new(:free, "Free to withdraw today", "The same number as Can move", free_cents)
  end

  def settling
    last = can.arriving.map(&:on).max
    ahead = last && last >= Date.current
    Part.new(:settling, "Still settling", ahead ? "Available by #{last.strftime('%B %-d')}" : "On its way into Stripe's available balance", can.arriving_cents)
  end

  def fees
    Part.new(:fees, "Kept for Stripe's own fees", "Ours today, and Stripe takes it as the month ends", can.fees.cents)
  end

  def credit
    Part.new(:credit, "Credit organizations haven't used", "They paid it, and it comes off their next bills", @money.unused_credit_cents)
  end

  def give_back
    Part.new(:give_back, "Overcharges to give back", "Bills that charged too much, under Charged too much", @money.owed_back_paid_cents)
  end

  # What the named parts leave over, when they leave anything.
  def held
    rest = ours_cents - free_cents - claims_cents
    Part.new(:held, "Held back for now", "A refund or a dispute Stripe hasn't taken yet, or money our records can't explain. Each is a line under Can move", rest) if rest.positive?
  end
end
