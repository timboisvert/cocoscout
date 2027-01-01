# frozen_string_literal: true

# A paid (or free) course registration becomes confirmed: once, whichever
# arrives first of the done page and the payment_intent.succeeded webhook.
# A payment that lands after the hold lapsed still counts while the seat is
# there; if the course filled meanwhile, the money goes straight back.
class CourseCheckoutSettlement
  class Error < StandardError; end

  # paid_cents is what the payment was for. A payment for another amount
  # than the registration now stands at (Pay what you can: the amount was
  # changed after this payment was started) goes straight back, and the
  # seat stays held for a payment of the amount they chose.
  def self.settle!(registration, payment_intent_id: nil, charge_id: nil, paid_cents: nil)
    registration.with_lock do
      return registration if registration.confirmed?
      # Paid over time, what's due now is the first payment (CoursePaymentPlans).
      due_cents = CoursePaymentPlans.due_now_cents(registration) || registration.total_cents
      return refund_other_amount!(registration, payment_intent_id, paid_cents) if paid_cents && paid_cents != due_cents
      # requested: approved a moment ago, its saved card just charged (CourseApproval).
      raise Error, "This registration can't be paid (#{registration.status})." unless registration.pending? || registration.expired? || registration.requested?

      offering = registration.course_offering
      if (registration.expired? || registration.hold_expired?) && offering.capacity.present? &&
         offering.confirmed_registrations_count >= offering.capacity
        return refund_late_payment!(registration, payment_intent_id)
      end

      begin
        registration.update!(status: "confirmed", paid_at: Time.current, expires_at: nil,
                             stripe_payment_intent_id: payment_intent_id || registration.stripe_payment_intent_id,
                             stripe_charge_id: charge_id || registration.stripe_charge_id)
      rescue ActiveRecord::RecordNotUnique
        # They got confirmed another way while this payment was in flight.
        return refund_late_payment!(registration, payment_intent_id)
      end
      CourseTax.record!(registration)
      registration.record_stripe_fee!
      # Paid over time: the plan starts with this payment and its card.
      CoursePaymentPlans.activate!(registration, payment_intent_id || registration.stripe_payment_intent_id)
      CourseRegistrationConfirmationJob.perform_later(registration.id)
      # The mailing lists they ticked on the sign-up page.
      FollowCourseStudentJob.perform_later(registration.id)
    end
    registration
  end

  def self.refund_late_payment!(registration, payment_intent_id)
    intent_id = payment_intent_id || registration.stripe_payment_intent_id
    Stripe::Refund.create({ payment_intent: intent_id }, { idempotency_key: "course-late-refund-#{registration.id}" }) if intent_id
    registration.update!(status: "refunded", refunded_at: Time.current, expires_at: nil, stripe_payment_intent_id: intent_id)
    Rails.logger.warn("[CourseCheckoutSettlement] registration #{registration.id} paid after the course filled; refunded")
    registration
  end
  private_class_method :refund_late_payment!

  def self.refund_other_amount!(registration, payment_intent_id, paid_cents)
    Stripe::Refund.create({ payment_intent: payment_intent_id }, { idempotency_key: "course-other-amount-#{payment_intent_id}" }) if payment_intent_id
    registration.update!(stripe_payment_intent_id: nil) if registration.stripe_payment_intent_id == payment_intent_id
    Rails.logger.warn("[CourseCheckoutSettlement] registration #{registration.id}: a payment of #{paid_cents} for a registration that owes another amount now; refunded")
    registration
  end
  private_class_method :refund_other_amount!
end
