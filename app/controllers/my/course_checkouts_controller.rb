# frozen_string_literal: true

module My
  # Paying for a course on our own page, the way tickets are bought: the
  # registration holds the seat for ten minutes (CourseCheckout), Stripe's
  # Payment Element takes the card, and the done page settles the
  # registration itself (CourseCheckoutSettlement) without waiting for the
  # webhook. A free course settles on the spot.
  class CourseCheckoutsController < ApplicationController
    include CourseStorefront

    MIN_SECONDS_TO_PAY = 3

    # A visitor is sent to the course page (with its account step), not the
    # app's sign-in.
    allow_unauthenticated_access
    before_action :ensure_user_is_signed_in
    before_action :ensure_course_is_open, only: :create
    before_action :set_registration, except: :create

    # "Register": hold the seat, then the checkout page.
    def create
      amount = PricingOptions.cents_from(params[:pwyc_other].presence || params[:pwyc_amount]) if @course_offering.pay_what_you_can?
      registration = CourseCheckout.start!(offering: @course_offering, user: Current.user, entry: course_place, amount_cents: amount)
      redirect_to my_course_checkout_show_path(code: @course_offering.short_code, token: registration.token)
    rescue CourseCheckout::Error => e
      redirect_to my_course_show_path(code: @course_offering.short_code), alert: e.message
    end

    def show
      return redirect_to(my_course_success_path(code: @course_offering.short_code, token: @registration.token)) if @registration.confirmed?
      return redirect_to(requested_path) if @registration.requested? || @registration.declined?

      # A course that approves each registration saves the card here and
      # charges it on approval (CourseApproval).
      @requesting = CourseApproval.requesting?(@registration)

      @expired = @registration.hold_expired? || !@registration.pending?
      @person = Current.user.person
      # The mailing list boxes a ticket checkout shows (FollowCheckout).
      @follow_boxes = FollowCheckout.boxes_for_course(@course_offering)
      @follow_ticked = FollowCheckout.ticked_by_default?(@storefront_organization)
      # Paying over time (CoursePaymentPlans): what's offered, and what's chosen.
      @pay_choices = @expired ? [] : CoursePaymentPlans.choices(@registration)
      @pay_plan = CoursePaymentPlans.pending_for(@registration)
    end

    # "How would you like to pay?": in full, or one of the ways the course
    # offers to pay over time. Back to checkout either way.
    def plan
      CoursePaymentPlans.choose!(@registration, params[:way].to_s)
      redirect_to my_course_checkout_show_path(code: @course_offering.short_code, token: @registration.token)
    rescue CoursePaymentPlans::Error => e
      redirect_to my_course_checkout_show_path(code: @course_offering.short_code, token: @registration.token), alert: e.message
    end

    # Pay what you can (Tim, 2026-12-19): the amount the student chose for
    # the course, or whether they cover the fees. Back to checkout either way.
    def amount
      if params.key?(:covered)
        CourseCheckout.choose_fees!(@registration, params[:covered] == "1")
      else
        cents = PricingOptions.cents_from(params[:pwyc_other].presence || params[:pwyc_amount])
        raise CourseCheckout::Error, "Enter an amount, like 25 or 25.00." if cents.nil?

        CourseCheckout.choose_amount!(@registration, cents)
      end
      redirect_to my_course_checkout_show_path(code: @course_offering.short_code, token: @registration.token)
    rescue CourseCheckout::Error => e
      redirect_to my_course_checkout_show_path(code: @course_offering.short_code, token: @registration.token, change: 1), alert: e.message
    end

    # Finish a free registration, or hand back the PaymentIntent's client
    # secret for Stripe to confirm.
    def pay
      return render(json: { redirect: my_course_success_path(code: @course_offering.short_code, token: @registration.token) }) if @registration.confirmed?
      return render(json: { error: "Your hold on your seat ran out. Please start again." }, status: :unprocessable_content) if @registration.hold_expired? || !@registration.pending?
      return render(json: { error: "Please try again." }, status: :unprocessable_content) unless human_pace?
      unless @registration.pwyc_state == :ready
        return render(json: { error: "Choose what you would like to pay first." }, status: :unprocessable_content)
      end

      if (problem = CourseCheckout.amount_problem(@registration))
        return render(json: { error: problem }, status: :unprocessable_content)
      end

      # Paying over time: the box has to be checked, and what it said is kept.
      @pay_plan = CoursePaymentPlans.pending_for(@registration)
      if @pay_plan && (problem = CoursePaymentPlans.agree!(@pay_plan, agreed: params[:agree_payments] == "1", request: request))
        return render(json: { error: problem }, status: :unprocessable_content)
      end

      remember_boxes
      if CourseApproval.requesting?(@registration)
        if @registration.total_cents.positive?
          intent = setup_intent
          # The card was saved on an earlier try that never came back here:
          # the request is in, with nothing more to confirm.
          return render(json: { client_secret: intent.client_secret }) unless intent.status == "succeeded"

          CourseApproval.request!(@registration, payment_method_id: intent.payment_method)
        else
          CourseApproval.request!(@registration)
        end
        return render(json: { redirect: requested_path })
      end
      if @registration.total_cents.zero?
        CourseCheckoutSettlement.settle!(@registration)
        return render(json: { redirect: my_course_success_path(code: @course_offering.short_code, token: @registration.token) })
      end

      render json: { client_secret: payment_intent.client_secret }
    rescue Stripe::StripeError => e
      Rails.logger.error("[CourseCheckouts] registration #{@registration.id}: #{e.message}")
      render json: { error: "We couldn't reach our payment processor. Please try again." }, status: :bad_gateway
    end

    # Stripe sends the student back here. The webhook is the source of truth,
    # but settle now too so the page tells the truth straight away.
    def done
      return saved_card_done if @registration.requested? || (@registration.pending? && CourseApproval.requesting?(@registration))

      if @registration.stripe_payment_intent_id.present? && !@registration.confirmed?
        intent = Stripe::PaymentIntent.retrieve(@registration.stripe_payment_intent_id)
        if intent.status == "succeeded"
          CourseCheckoutSettlement.settle!(@registration, payment_intent_id: intent.id, charge_id: intent.latest_charge, paid_cents: intent.amount)
        elsif intent.status == "requires_payment_method"
          return redirect_to(my_course_checkout_show_path(code: @course_offering.short_code, token: @registration.token),
                             alert: "That payment didn't go through. Please try another way to pay.")
        end
      end
      redirect_to my_course_success_path(code: @course_offering.short_code, token: @registration.token)
    rescue Stripe::StripeError => e
      Rails.logger.error("[CourseCheckouts] done for registration #{@registration.id}: #{e.message}")
      redirect_to my_course_success_path(code: @course_offering.short_code, token: @registration.token)
    end

    # A request for a seat in a course that approves each registration: it
    # is in, or it was turned down (CourseApproval).
    def requested
      return redirect_to(my_course_success_path(code: @course_offering.short_code, token: @registration.token)) if @registration.confirmed?
      return redirect_to(my_course_checkout_show_path(code: @course_offering.short_code, token: @registration.token)) unless @registration.requested? || @registration.declined?

      @production = @course_offering.production
    end

    # Change card, for a course paid over time: the card processor's own
    # page, and back. A payment that didn't go through is tried on the new
    # card straight away (CoursePaymentPlans).
    def card
      session = CoursePaymentPlans.change_card_session!(
        @registration,
        success_url: "#{my_course_checkout_card_done_url(code: @course_offering.short_code, token: @registration.token)}?session_id={CHECKOUT_SESSION_ID}",
        cancel_url: registration_url
      )
      redirect_to session.url, allow_other_host: true
    rescue CoursePaymentPlans::Error, Stripe::StripeError => e
      Rails.logger.error("[CourseCheckouts] change card for registration #{@registration.id}: #{e.message}")
      redirect_to registration_url, alert: "We couldn't open the page to change your card. Please try again."
    end

    def card_done
      CoursePaymentPlans.finish_card_change!(@registration, params[:session_id].to_s)
      redirect_to registration_url, notice: "Your card is changed. Your payments are charged to the new card from now on."
    rescue CoursePaymentPlans::Error, Stripe::StripeError => e
      Rails.logger.error("[CourseCheckouts] card done for registration #{@registration.id}: #{e.message}")
      redirect_to registration_url, alert: "That card wasn't saved. Your payments stay on the card you had."
    end

    private

    def registration_url = my_course_success_url(code: @course_offering.short_code, token: @registration.token)

    def requested_path = my_course_checkout_requested_path(code: @course_offering.short_code, token: @registration.token)

    # Stripe sends the student back here with their card saved: the request is in.
    def saved_card_done
      if @registration.pending? && @registration.stripe_setup_intent_id.present?
        intent = Stripe::SetupIntent.retrieve(@registration.stripe_setup_intent_id)
        if intent.status == "succeeded"
          CourseApproval.request!(@registration, payment_method_id: intent.payment_method)
        else
          return redirect_to(my_course_checkout_show_path(code: @course_offering.short_code, token: @registration.token),
                             alert: "That card couldn't be saved. Please try another way to pay.")
        end
      end
      redirect_to requested_path
    rescue CourseApproval::Error => e
      redirect_to my_course_show_path(code: @course_offering.short_code), alert: e.message
    rescue Stripe::StripeError => e
      Rails.logger.error("[CourseCheckouts] saved card for registration #{@registration.id}: #{e.message}")
      redirect_to my_course_checkout_show_path(code: @course_offering.short_code, token: @registration.token),
                  alert: "We couldn't reach our payment processor. Please try again."
    end

    # One saved card per request: a customer for this registration, and a
    # SetupIntent the page confirms. Nothing is charged until it is approved.
    def setup_intent
      if @registration.stripe_setup_intent_id.present?
        intent = Stripe::SetupIntent.retrieve(@registration.stripe_setup_intent_id)
        return intent if %w[requires_payment_method requires_confirmation requires_action succeeded].include?(intent.status)
      end

      metadata = card_metadata
      customer_id = card_customer_id
      intent = Stripe::SetupIntent.create(
        # Cards only: a card charged on approval answers at once, paid or
        # refused. A bank debit would sit "processing" for days.
        { customer: customer_id, usage: "off_session", allowed_payment_method_types: [ "card" ], metadata: metadata },
        { idempotency_key: "course-request-card-#{@registration.id}" }
      )
      @registration.update!(stripe_customer_id: customer_id, stripe_setup_intent_id: intent.id)
      intent
    end

    def card_metadata
      { type: "course_registration_request", course_registration_id: @registration.id, course_offering_id: @course_offering.id, person_id: @registration.person_id }
    end

    # The customer record a registration's saved card sits on: one per
    # registration, made when a card is first kept for it.
    def card_customer_id
      return @registration.stripe_customer_id if @registration.stripe_customer_id.present?

      person = @registration.person
      id = Stripe::Customer.create({ name: person.name, email: person.email.presence || Current.user.email_address, metadata: card_metadata },
                                   { idempotency_key: "course-request-customer-#{@registration.id}" }).id
      @registration.update!(stripe_customer_id: id)
      id
    end

    # The shared payment box tells a superadmin (or anyone in development)
    # when Stripe's publishable key is missing.
    def superadmin_viewer?
      authenticated? && Current.user&.superadmin?
    end
    helper_method :superadmin_viewer?

    # The token is the key, and it's the signed-in person's own.
    def set_registration
      @registration = @course_offering.course_registrations.find_by!(token: params[:token], person: Current.user.person)
    end

    # The mailing list boxes they ticked, kept on the registration until it
    # is confirmed (FollowCourseStudentJob). Nobody joins anything before then.
    def remember_boxes
      boxes = FollowCheckout.boxes_for_course(@course_offering)
      return if boxes.empty? || !params.key?(:follow_list_ids)

      @registration.update!(follow_list_ids: FollowCheckout.chosen_ids(params, boxes))
    end

    # The honeypot is empty and the student spent a human amount of time here.
    def human_pace?
      if params[:website].present?
        Rails.logger.warn("[CourseCheckouts] honeypot tripped registration=#{@registration.id} ip=#{request.remote_ip}")
        return false
      end
      @registration.created_at <= MIN_SECONDS_TO_PAY.seconds.ago
    end

    # One PaymentIntent per registration, reused if they try again, re-priced
    # if the amount moved.
    def payment_intent
      # Paying over time, only the first payment is charged now, and its
      # card is kept for the rest (CoursePaymentPlans).
      due = CoursePaymentPlans.due_now_cents(@registration) || @registration.total_cents
      saved = @pay_plan ? { customer: card_customer_id, setup_future_usage: "off_session" } : {}
      if @registration.stripe_payment_intent_id.present?
        intent = Stripe::PaymentIntent.retrieve(@registration.stripe_payment_intent_id)
        return intent if intent.amount == due && %w[requires_payment_method requires_confirmation requires_action].include?(intent.status) &&
                         intent.try(:setup_future_usage).present? == @pay_plan.present?
      end

      organization_id = @course_offering.production.organization_id
      intent = Stripe::PaymentIntent.create(
        {
          amount: due, currency: @registration.currency.presence || "usd",
          automatic_payment_methods: { enabled: true },
          description: "#{@course_offering.title} · #{@storefront_organization.name}",
          metadata: { type: "course_registration", course_registration_id: @registration.id, course_offering_id: @course_offering.id,
                      person_id: @registration.person_id, organization_id: organization_id },
          transfer_group: "org_#{organization_id}",
          **StatementDescriptor.params_for(@storefront_organization), **saved
        },
        { idempotency_key: "course-registration-#{@registration.id}-#{due}#{'-saved' if saved.any?}" }
      )
      @registration.update!(stripe_payment_intent_id: intent.id)
      intent
    end
  end
end
