# frozen_string_literal: true

# Refunds one confirmed course registration, as a ticket is refunded
# (TicketOrderRefund): everything the student paid goes back, or with
# keep_fees: true the course and its tax only. Our 50 cents is never kept on
# a refund; card processing is not returned to us, so it comes out of the
# organization's money.
#
# Reserves the money on the org's
# cash ledger, sends the refund through Stripe, marks the registration refunded
# (which dissolves what anyone was owed from it — CourseRegistration's payout
# resync), and releases the reservation if Stripe says no.
#
# The one place a refund happens, whether a manager clicks it on the course page
# or a whole course is cancelled (CourseCancellationJob). Never call Stripe from
# here on a request thread for more than one registration — the job exists for
# that.
class CourseRegistrationRefundService
  Result = Struct.new(:ok, :error, keyword_init: true) do
    def ok? = ok
  end

  def self.call(registration, notify: true, keep_fees: false)
    new(registration, notify: notify, keep_fees: keep_fees).call
  end

  def initialize(registration, notify: true, keep_fees: false)
    @registration = registration
    @notify = notify
    # Only fees the student paid on top can be kept.
    @keep_fees = keep_fees && registration.buyer_fee_cents.to_i.positive?
  end

  def call
    return Result.new(ok: false, error: "Only confirmed registrations can be refunded.") unless @registration.confirmed?

    # Nothing was ever charged — just mark it.
    if @registration.stripe_payment_intent_id.blank?
      @registration.refund!
      tell_student
      return Result.new(ok: true)
    end

    # Paid over time: each payment that was made goes back, and the rest
    # are never charged (CoursePaymentPlans).
    if CoursePaymentPlans.on_plan?(@registration)
      result = CoursePaymentPlans.refund!(@registration, keep_fees: @keep_fees)
      tell_student(@registration.refunded_cents.to_i) if @registration.refunded?
      return Result.new(ok: result.ok?, error: result.error)
    end

    # The refund leaves the shared Stripe balance, so it must fit within this
    # org's own held money — reserve it on the cash ledger first. The seat's
    # own money counts while it's still waiting its two days, as a donation's
    # and a membership's do, so a seat refunded the day it was paid is
    # treated as it would be two days later.
    back = @registration.refund_amount_cents(keep_fees: @keep_fees)
    net = @registration.refund_debit_cents(back)
    if net.positive?
      begin
        OrgCashEntry.debit!(
          organization: @registration.organization,
          amount_cents: net,
          source: @registration,
          entry_type: "refund",
          description: "Refund of course registration ##{@registration.id}",
          held_for_it_cents: CocoScoutBalance.own_settling_cents(@registration, "course_registration")
        )
      rescue OrgCashEntry::InsufficientFunds
        return Result.new(ok: false, error: "Your organization's held balance can't cover this refund right now.")
      end
    end

    refund = Stripe::Refund.create(
      { payment_intent: @registration.stripe_payment_intent_id,
        metadata: { organization_id: @registration.organization&.id, course_registration_id: @registration.id } }
        .merge(@keep_fees ? { amount: back } : {}),
      # A second click, or a job that runs twice at once, must not send the
      # money back twice. Stripe answers a repeated key with the first
      # answer, a failure too, so the key changes every ten minutes: a
      # refund Stripe refused can be tried again, as CourseCancellationJob does.
      { idempotency_key: "course-registration-refund-#{@registration.id}-#{back}-#{Time.current.to_i / 600}" }
    )
    # The webhook will also call refund! when charge.refunded fires; marking it
    # here gives immediate feedback and captures the exact Stripe refund id.
    @registration.refund!(stripe_refund_id: refund.id, refunded_cents: back)
    tell_student(back)
    Result.new(ok: true)
  rescue Stripe::StripeError => e
    # The money never left — release the reservation.
    OrgCashEntry.unpost!(source: @registration, entry_type: "refund")
    Result.new(ok: false, error: "Refund failed: #{e.message}")
  end

  private

  def tell_student(amount_cents = @registration.total_cents)
    CourseRegistrationMailer.refunded(@registration, amount_cents: amount_cents).deliver_later if @notify
  end
end
