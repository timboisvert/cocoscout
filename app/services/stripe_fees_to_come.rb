# frozen_string_literal: true

# The fees Stripe bills CocoScout later and takes straight from its Stripe
# balance: Connect (all at once, around midnight as the month ends), and the
# smaller ones it takes as the month goes (Billing, Terminal, Invoicing).
# This month's aren't known until they're taken, so last month's are the
# guide, less what's already been taken for this month, so nothing is
# counted twice.
#
# Card processing isn't one of these. Stripe takes it from each charge, so
# it's gone before the money is available.
class StripeFeesToCome
  # Connect's fees for a month can come in the first hours of the next.
  # After this many days they've come, or there were none.
  LATE_UNTIL_DAY = 5

  def initialize(now: Time.current)
    @month = now.in_time_zone.to_date.beginning_of_month
    @late_possible = now.in_time_zone.to_date.day <= LATE_UNTIL_DAY
  end

  def cents
    late_connect_cents + connect_cents + other_cents
  end

  # Only this month's, for its profit: last month's late Connect fee is last month's.
  def this_month_cents = connect_cents + other_cents

  # In words, and that it's a guess.
  def detail
    return "None expected: none were taken last month" if cents.zero? && guide.empty?
    return "#{@month.strftime('%B')}'s are already taken" if cents.zero?

    taken = taken_this_month_cents
    words = +"About this much for #{@month.strftime('%B')}, going by #{guide_month.strftime('%B')}'s #{usd(guide.values.sum)}"
    words << "; #{usd(taken)} of it is already taken" if taken.positive?
    words << ". #{@month.prev_month.strftime('%B')}'s hasn't been taken yet, so it's counted too" if late_connect_cents.positive?
    words
  end

  private

  # Last month's Connect fee, when it hasn't been taken yet.
  def late_connect_cents
    @late_possible && last_month["Connect"].to_i.zero? ? month_before["Connect"].to_i : 0
  end

  # All of Connect's lines come within minutes of each other, so once one
  # has, the month's is taken.
  def connect_cents
    so_far["Connect"].to_i.positive? ? 0 : guide["Connect"].to_i
  end

  def other_cents
    guide.except("Connect").sum { |name, amount| [ amount - so_far[name].to_i, 0 ].max }
  end

  def taken_this_month_cents = so_far.values.sum

  def guide_month = late_connect_cents.positive? ? @month.prev_month(2) : @month.prev_month
  def guide = late_connect_cents.positive? ? month_before : last_month

  def so_far = @so_far ||= taken_for(@month)
  def last_month = @last_month ||= taken_for(@month.prev_month)
  def month_before = @month_before ||= taken_for(@month.prev_month(2))

  # What Stripe took for a month, by product. The ledger dates Connect's fee
  # to the month it's for (CocoScoutLedgerPoster.fee_period_end).
  def taken_for(month)
    CocoScoutLedgerEntry.where(entry_type: "stripe_fee", occurred_at: month.in_time_zone.all_month).pluck(:description, :amount_cents)
                        .group_by { |description, _| description.to_s[/\A[A-Za-z]+/] || "Other" }
                        .transform_values { |rows| [ -rows.sum(&:last), 0 ].max }.select { |_, amount| amount.positive? }
  end

  def usd(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
end
