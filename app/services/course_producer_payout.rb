# frozen_string_literal: true

# Paying a run on the Producer plan, in one step from the run's Money (the
# courses refresh, Tim 2026-12-21): everyone CocoScout pays from this run
# joins the organization's open payout run, the $5.00 for each instructor
# CocoScout pays is taken from the organization's share, and the run is paid
# from the money CocoScout holds. Pro organizations never come here: their
# instructors join the one payout run in Money.
class CourseProducerPayout
  Result = Data.define(:ok, :message) do
    def ok? = ok
  end

  def self.pay!(payout, by:)
    organization = payout.course_offering.production.organization
    settlement = CoursePayoutSettlement.new(payout)
    money = ->(cents) { ActiveSupport::NumberHelper.number_to_currency(cents / 100.0) }

    if settlement.fee_cents.positive? && settlement.org_receives_cents.negative?
      names = settlement.fee_people.map(&:name).to_sentence
      return Result.new(false, "#{organization.name} keeps #{money.call(settlement.org_receives_cents + settlement.fee_cents)} from this run, which is less than the #{money.call(settlement.fee_cents)} for paying #{names}. Pay #{names} yourself, or wait until the run has taken in more.")
    end
    return Result.new(false, "Payouts aren't set up yet.") if Stripe.api_key.blank?

    added = nil
    ActiveRecord::Base.transaction do
      people = settlement.fee_people
      added = CoursePayoutRunService.add_to_run!(payout, added_by: by)
      people.each { |person| CourseInstructorPayFee.charge!(organization: organization, person: person, payout: payout) }
    end
    return Result.new(false, "Nobody can be paid yet. Each person needs a bank account before money can be sent.") if added.added.zero?

    run = added.batch
    if run.items.pending.sum(:amount_cents) > run.held_cents
      return Result.new(false, "This payout run also holds pay that comes from your bank. Pay it from Money, under Payout runs.")
    end

    PayoutBatchService.fund!(run)
    paid = run.reload.items.paid.count
    waiting = run.items.where.not(status: "paid").count
    words = "Paid #{paid} #{'person'.pluralize(paid)} to their bank."
    words += " #{waiting} couldn't be sent yet." if waiting.positive?
    Result.new(true, words)
  rescue PayoutBatchService::Error => e
    Result.new(false, e.message)
  end
end
