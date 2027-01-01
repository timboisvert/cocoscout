# frozen_string_literal: true

# A course that approves each registration before the student is charged
# (CourseSetup#approval_required; Tim, 2026-12-10: "they sign up, they pay,
# and then if it's approved, then they get charged").
#
# The student goes through the same checkout page, but their card is saved,
# not charged (a SetupIntent), and the registration waits as "requested",
# holding its seat at the price of that day. Approving charges the saved
# card and confirms the registration the way a payment does
# (CourseCheckoutSettlement). If the card can't be charged then, the seat is
# held for PAY_WITHIN and the student is emailed a link to pay another way.
# Declining charges nothing and frees the seat.
class CourseApproval
  class Error < StandardError; end

  # How long an approved student whose saved card failed has to pay.
  PAY_WITHIN = 3.days

  class << self
    def required?(offering)
      (offering.course_setup || CourseSetup.new(production: offering.production)).approval?
    end

    # Whether this registration's checkout saves a card and requests a seat,
    # in place of paying now. Once approved, it is an ordinary payment.
    def requesting?(registration)
      required?(registration.course_offering) && registration.approved_at.nil?
    end

    # The checkout page is done: the card is saved (or nothing is owed).
    def request!(registration, customer_id: nil, setup_intent_id: nil, payment_method_id: nil)
      changed = registration.with_lock do
        next false unless registration.pending?
        # A hold that ran out and was not swept yet no longer keeps the seat:
        # someone else may have requested it since.
        raise Error, "Your hold on your seat ran out, and the last seat was taken. Nothing was charged." if registration.hold_expired? && registration.course_offering.full?

        registration.update!(status: "requested", requested_at: Time.current, expires_at: nil,
                             stripe_customer_id: customer_id || registration.stripe_customer_id,
                             stripe_setup_intent_id: setup_intent_id || registration.stripe_setup_intent_id,
                             stripe_payment_method_id: payment_method_id)
        true
      end
      return registration unless changed

      CourseRegistrationMailer.requested(registration).deliver_later
      notify_team(registration)
      registration
    end

    # Charge the saved card and confirm the registration. Returns :confirmed,
    # or :needs_payment when the card couldn't be charged.
    def approve!(registration, by:)
      raise Error, "This registration isn't waiting for approval." unless registration.requested?
      raise Error, "This run was cancelled, so nobody can be approved for it." if registration.course_offering.cancelled?

      registration.update!(approved_at: Time.current, decided_by: by)
      if registration.total_cents.zero?
        CourseCheckoutSettlement.settle!(registration)
        return :confirmed
      end

      intent = charge(registration)
      case intent&.status
      when "succeeded"
        CourseCheckoutSettlement.settle!(registration, payment_intent_id: intent.id, charge_id: intent.latest_charge, paid_cents: intent.amount)
        :confirmed
      when "processing"
        # Still going through: it is neither paid nor refused. The request
        # stays as it is, and the payment's webhook registers the student
        # (StripeWebhooksController#handle_course_registration_payment).
        # Sending a link to pay another way here would charge them twice.
        :processing
      else
        needs_payment!(registration)
      end
    end

    # The run was cancelled while this request waited: the request ends, the
    # saved card is forgotten, and nothing is charged (CourseCancellationJob).
    def cancel_request!(registration)
      return registration unless registration.requested?

      registration.cancel!
      forget_card(registration)
      registration
    end

    def decline!(registration, by:)
      raise Error, "This registration isn't waiting for approval." unless registration.requested?

      registration.update!(status: "declined", declined_at: Time.current, decided_by: by)
      forget_card(registration)
      CourseRegistrationMailer.declined(registration).deliver_later
      registration
    end

    def waiting(offering)
      offering.course_registrations.requested.includes(:person).order(:requested_at, :id)
    end

    private

    def charge(registration)
      return nil if registration.stripe_customer_id.blank? || registration.stripe_payment_method_id.blank?

      offering = registration.course_offering
      organization = offering.production.organization
      # Paid over time: only the first payment is charged on approval, and
      # the rest are dated from today (CoursePaymentPlans).
      plan = CoursePaymentPlans.pending_for(registration)
      CoursePaymentPlans.redate!(plan, CoursePrices.today(offering)) if plan
      amount = CoursePaymentPlans.due_now_cents(registration) || registration.total_cents
      intent = Stripe::PaymentIntent.create(
        {
          amount: amount, currency: registration.currency.presence || "usd",
          customer: registration.stripe_customer_id, payment_method: registration.stripe_payment_method_id,
          allowed_payment_method_types: [ "card" ], off_session: true, confirm: true,
          description: "#{offering.title} · #{organization.name}",
          metadata: { type: "course_registration", course_registration_id: registration.id, course_offering_id: offering.id,
                      person_id: registration.person_id, organization_id: organization.id },
          transfer_group: "org_#{organization.id}",
          **StatementDescriptor.params_for(organization)
        },
        { idempotency_key: "course-approval-card-#{registration.id}-#{amount}" }
      )
      registration.update!(stripe_payment_intent_id: intent.id)
      intent
    rescue Stripe::CardError => e
      Rails.logger.warn("[CourseApproval] registration #{registration.id}: the saved card was refused: #{e.message}")
      nil
    end

    # Approved, but the saved card couldn't be charged: the seat is theirs
    # for PAY_WITHIN, and the checkout page takes a payment as usual.
    def needs_payment!(registration)
      registration.update!(status: "pending", expires_at: PAY_WITHIN.from_now, stripe_payment_intent_id: nil)
      CourseRegistrationMailer.approved_pay(registration).deliver_later
      :needs_payment
    end

    def forget_card(registration)
      return if registration.stripe_payment_method_id.blank?

      Stripe::PaymentMethod.detach(registration.stripe_payment_method_id)
    rescue Stripe::StripeError => e
      Rails.logger.warn("[CourseApproval] registration #{registration.id}: couldn't forget the card: #{e.message}")
    end

    # The course's team hears that someone requested a seat, as a notification.
    def notify_team(registration)
      offering = registration.course_offering
      production = offering.production
      options = Rails.application.config.action_mailer.default_url_options || {}
      NotificationDeliveryService.deliver_to_team(
        template_key: "course_request_team", production: production,
        variables: { person_name: registration.person&.name || "Someone", course_title: offering.title,
                     run_url: Rails.application.routes.url_helpers.manage_course_offering_url(offering, **options) }
      )
    rescue StandardError => e
      Rails.logger.error("[CourseApproval] team notice for registration #{registration.id}: #{e.class}: #{e.message}")
    end
  end
end
