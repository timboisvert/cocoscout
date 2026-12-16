# frozen_string_literal: true

# Can move: the most CocoScout can safely send from Stripe to its bank now.
# It starts from what Stripe has available and takes away only what has to
# stay there, line by line:
#
#   Stripe's available balance
#   - the organizations' money in it (every balance above zero, less what of
#     it is still settling): payout runs, refunds, and withdrawals are paid
#     from this same balance
#   - payments that aren't anyone's yet, and Stripe's fee on them
#   - refunds Stripe hasn't taken yet, and overcharges to give back
#   - disputes Stripe hasn't taken yet. One it has taken already left both
#     Stripe and the organization's balance, so it isn't taken away again
#   - credit organizations haven't used yet (they paid it; it's on their
#     next bills)
#   - Stripe's own fees still to come (StripeFeesToCome). Card processing is
#     never here: Stripe takes it from each charge before the money arrives
#   - anything in Stripe our records can't explain
#
# The bills paid from the company's bank (Amazon, Claude) are never here:
# money left in Stripe can't pay them. They're in BankMustMove.
#
# Stripe's figures and the organizations' both come from the same daily
# check, so the lines describe one moment. A withdrawal runs a fresh check
# first (Superadmin::FinancesController#withdraw).
class StripeCanMove
  Line = Data.define(:label, :detail, :cents)

  # The least Stripe will pay out.
  LEAST_PAYOUT_CENTS = 100

  def initialize(money:, check: money.check, now: Time.current)
    @money = money
    @check = check
    @now = now
  end

  # Nil until Stripe has been asked for its available balance.
  def cents
    return nil unless known?

    [ lines.sum(&:cents), 0 ].max
  end

  def known? = !available_cents.nil?
  def any? = cents.to_i >= LEAST_PAYOUT_CENTS

  # How far below zero the lines go: what has to come back before anything
  # can move.
  def under_cents
    known? ? [ -lines.sum(&:cents), 0 ].max : 0
  end

  # Our records and Stripe disagree, so nothing is sent until they match.
  def records_differ?
    @check.present? && (@check.difference_cents.to_i.nonzero? || !@check.details.fetch("import_complete", true)) ? true : false
  end

  def as_of = @check&.checked_at

  # The first line is what's there; each one after takes away from it.
  def lines
    @lines ||= [
      Line.new("Stripe's available balance", "What Stripe would pay out today. Card processing is already out of it.", available_cents.to_i),
      Line.new("Organizations' money in it", organizations_detail, -organizations_cents),
      optional("Payments that aren't anyone's yet", "Bank debits that can still bounce, and Stripe's fee on them", -unlanded_cents),
      Line.new("Refunds Stripe hasn't taken yet", unsent_ticket_refunds_cents.zero? ? "None waiting. A refund leaves Stripe when it's made" : "Already given back on our side, and about to leave Stripe", -unsent_ticket_refunds_cents),
      optional("Overcharges to give back", "Bills that charged too much, under Charged too much", -@money.owed_back_paid_cents),
      Line.new("Disputes Stripe hasn't taken yet", disputes_detail, -dispute_reserve_cents),
      optional("Credit organizations haven't used", "They paid it, and it comes off their next bills", -@money.unused_credit_cents),
      Line.new("Stripe's own fees still to come", fees.detail, -fees.cents),
      optional("Money in Stripe our records can't explain", "Not counted as ours until it's explained on Stripe check", -unexplained_cents),
      optional("Ours that has left since that check", "A withdrawal, or a fee Stripe took", -left_since_check_cents)
    ].compact
  end

  def fees = @fees ||= StripeFeesToCome.new(now: @now)

  # Ours that's still settling, by the day it becomes available.
  def arriving
    @arriving ||= settling.select { |day| day.ours_cents.positive? }
  end

  def arriving_cents = arriving.sum(&:ours_cents)

  private

  def available_cents = @money.stripe_available_cents

  def settling
    @settling ||= known? ? (StripeSettling.from_check(@check) || StripeSettling.days) : []
  end

  # What the organizations have of the available balance. One organization
  # below zero never lowers what the others are owed.
  def organizations_cents
    [ owed_to_organizations_cents - organizations_settling_cents, 0 ].max
  end

  # What of theirs is still settling. When the settling lines add up to more
  # than Stripe called pending at that check (a sale came in after it), the
  # extra isn't counted: it would make too little look like theirs.
  def organizations_settling_cents
    pending = @check.details["stripe_pending_cents"]
    extra = pending ? [ settling.sum(&:cents) - pending, 0 ].max : 0
    [ settling.sum(&:orgs_cents) - extra, 0 ].max
  end

  def owed_to_organizations_cents
    @check.held_for_orgs_cents + below_zero_cents
  end

  def below_zero_cents
    @below_zero_cents ||= @check.details["orgs_below_zero_cents"] ||
                          OrgCashEntry.group(:organization_id).sum(:amount_cents).values.select(&:negative?).sum.abs
  end

  def organizations_detail
    still = organizations_settling_cents
    words = "Their payouts, refunds, and withdrawals are paid from this same balance"
    return words unless known? && still.positive?

    "#{words}. They have #{usd(owed_to_organizations_cents)} in all; #{usd(still)} of it is still settling"
  end

  # Stripe shows a bank debit before anyone's balance takes it. What's still
  # settling isn't in the available balance; the rest is, and isn't ours.
  def unlanded_cents
    [ @check.details["in_transit_cents"].to_i - settling.sum(&:waiting_cents), 0 ].max
  end

  # Refunds our records have made and Stripe hasn't shown yet.
  def unsent_ticket_refunds_cents
    @unsent_ticket_refunds_cents ||= TicketRefund.where(status: "pending")
                                                 .where.not(id: StripeBalanceTransaction.where(matched_type: "TicketRefund").select(:matched_id))
                                                 .sum(:amount_cents)
  end

  # A bank's inquiry: Stripe takes the money only if it becomes a dispute,
  # and our records take it from the organization only then (TicketDispute).
  def inquiries
    @inquiries ||= ChargeDispute.open_inquiries.to_a
  end

  def dispute_reserve_cents
    inquiries.sum { |dispute| dispute.amount_cents.to_i + TicketDispute::STRIPE_FEE_CENTS }
  end

  def disputes_detail
    return "#{count(inquiries.size, 'bank inquiry')} that could become #{inquiries.one? ? 'a dispute' : 'disputes'}, with Stripe's fee" if inquiries.any?

    taken = ChargeDispute.still_open.count
    return "None open" if taken.zero?

    "#{count(taken, 'dispute')} open. Stripe already took that money, and it's out of the organization's balance too, so it isn't taken away twice"
  end

  # More in Stripe than our records add up to, beyond the refunds already
  # taken away. An open inquiry is in neither, so it's never part of this.
  # Less than they add up to needs no line: it's less available already.
  def unexplained_cents
    [ @check.difference_cents.to_i - unsent_ticket_refunds_cents, 0 ].max
  end

  def left_since_check_cents
    [ @check.cocoscout_cents - @money.ours_in_stripe_cents, 0 ].max
  end

  def optional(label, detail, cents) = cents.zero? ? nil : Line.new(label, detail, cents)
  def count(number, word) = number == 1 ? "1 #{word}" : "#{number} #{word.pluralize}"
  def usd(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
end
