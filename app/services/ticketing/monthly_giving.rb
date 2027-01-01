# frozen_string_literal: true

module Ticketing
  # A monthly donation (the 1.7 plan's §7): "Give monthly" on the donation
  # page or a campaign's page. The first month is given at checkout with
  # the card saved; after that the same amount is charged to the saved card
  # on the same day each month until the donor stops.
  #
  # Each month's gift is a TicketDonation of its own, on a payment of its
  # own (TicketPurchase), settled and posted the way any donation is, so
  # campaigns, funds, and year-end letters need nothing new. The plan
  # (TicketPaymentPlan, kind donation_monthly) holds what was agreed to;
  # each TicketPlanPayment is one month, and what it made is that month's
  # donation. Nothing is owed: a donor who stops just stops.
  class MonthlyGiving
    class Error < StandardError; end

    KIND = "donation_monthly"
    # A checkout that was opened and never paid leaves its plan behind this long.
    FORGET_AFTER = 2.days

    class << self
      # Monthly donations need a saved card, and a saved card is on a patron.
      def offered?(organization) = Patrons.for?(organization)

      # The monthly donation this month's gift belongs to, or nil.
      def plan_for(donation)
        return nil unless donation

        payment = TicketPlanPayment.where(made: donation).includes(:ticket_payment_plan).first
        payment&.plan if payment&.plan&.kind == KIND
      end

      # The month a donation is: its TicketPlanPayment.
      def month_of(donation) = TicketPlanPayment.find_by(made: donation)

      def scope(organization) = TicketPaymentPlan.where(organization_id: organization.id, kind: KIND)

      def money(cents)
        ActiveSupport::NumberHelper.number_to_currency(cents / 100.0).delete_suffix(".00")
      end

      # "the 14th of each month"
      def day_words(date)
        date.day > 28 ? "the #{date.day.ordinalize} of each month, or the last day of a shorter month" : "the #{date.day.ordinalize} of each month"
      end

      # The words beside the unchecked box, which are also the proof kept.
      def consent_words(total_cents, on = Date.current)
        "Give #{money(total_cents)} each month. We'll charge #{money(total_cents)} to the card I pay with today, and again on #{day_words(on)}, " \
          "until I stop it. I can stop it any time from any receipt."
      end

      # "Give monthly" was chosen on the page: the donation's checkout
      # becomes a monthly one.
      def start!(purchase)
        donation = purchase.ticket_donations.find_by(status: "pending")
        raise Error, "Monthly donations aren't offered here." unless donation && offered?(purchase.organization)

        plan = TicketPaymentPlan.create!(organization: purchase.organization, kind: KIND, status: "pending", amount_cents: donation.total_cents,
                                         donation_campaign_id: donation.donation_campaign_id, email: donation.donor_email, name: donation.donor_name)
        plan.payments.create!(organization: plan.organization, position: 1, due_on: Date.current, amount_cents: donation.total_cents, made: donation)
        plan
      end

      # At Pay: the box has to be checked. Keeps what was agreed to, and
      # returns an error's words, or nil.
      def agree!(plan, donation, agreed:, request: nil)
        return "Check the box to give monthly." unless agreed

        words = consent_words(donation.total_cents)
        plan.update!(email: donation.donor_email, name: donation.donor_name, amount_cents: donation.total_cents,
                     consent: { words: words, at: Time.current.iso8601, ip: request&.remote_ip, browser: request&.user_agent.to_s.first(300),
                                email: donation.donor_email, name: donation.donor_name })
        nil
      end

      # The payment keeps its card, on the donor's own customer record.
      def saved_card_params(plan)
        patron = Patrons.attach!(plan.organization, email: plan.email, name: plan.name)
        return {} unless patron

        { customer: SavedCards.customer_for!(patron), setup_future_usage: "off_session" }
      end

      # The first month is given: the plan starts, with the card it was paid with.
      def activate!(purchase, payment_intent_id)
        donation = purchase.ticket_donations.find { |gift| gift.paid? }
        plan = plan_for(donation)
        return unless plan&.status == "pending"

        patron = Patrons.attach!(plan.organization, email: plan.email, name: plan.name)
        return give_up!(plan, donation) unless patron && payment_intent_id.present?

        SavedCards.remember_from_intent!(patron, payment_intent_id)
        return give_up!(plan, donation) if patron.card_payment_method_id.blank?

        first = plan.payments.first
        given_on = Date.current
        plan.transaction do
          plan.update!(status: "active", patron: patron, amount_cents: donation.total_cents, next_due_on: given_on >> 1,
                       consent: plan.consent.merge("card" => SavedCards.words(patron)))
          first.update!(due_on: given_on, status: "paid", paid_at: donation.paid_at || Time.current, stripe_payment_intent_id: payment_intent_id,
                        tries: 1, last_tried_at: Time.current, **money_of(donation))
          plan.payments.create!(organization: plan.organization, position: 2, due_on: plan.next_due_on, amount_cents: plan.amount_cents)
        end
        receipt!(plan, donation)
        plan
      rescue Stripe::StripeError => e
        Rails.logger.error("[MonthlyGiving] plan #{plan&.id}: couldn't keep the card: #{e.message}")
        give_up!(plan, donation)
      end

      # Daily (MembershipSweepJob): every month that's due, or due another try.
      def run!(today = Date.current)
        TicketPlanPayment.open.where("due_on <= ?", today).joins(:ticket_payment_plan)
                         .where(ticket_payment_plans: { kind: KIND, status: "active" }).includes(:ticket_payment_plan).find_each do |payment|
          charge!(payment, today: today) if payment.try_now?(today)
        rescue StandardError => e
          raise if Rails.env.test?

          Rails.logger.error("[MonthlyGiving] payment #{payment.id}: #{e.class}: #{e.message}")
        end
        forget_unpaid!
      end

      # One try at one month: a donation of its own, charged to the saved
      # card with the donor away.
      def charge!(payment, today: Date.current)
        plan = payment.plan
        patron = plan.patron
        organization = plan.organization
        return end_plan!(plan, payment) unless taking_donations?(organization)
        return failed!(payment, "No card is saved.") if patron&.card_payment_method_id.blank? || patron.stripe_customer_id.blank?

        donation = donation_for(payment, plan)
        purchase = donation.ticket_purchase
        intent = Stripe::PaymentIntent.create(
          { amount: purchase.total_cents, currency: "usd", customer: patron.stripe_customer_id, payment_method: patron.card_payment_method_id,
            confirm: true, off_session: true,
            description: "Monthly donation · #{organization.name}".first(250),
            metadata: { type: "ticket_purchase", ticket_purchase_id: purchase.id, organization_id: organization.id,
                        ticket_donation_id: donation.id, ticket_plan_payment_id: payment.id },
            transfer_group: "org_#{organization.id}", **StatementDescriptor.params_for(organization) },
          { idempotency_key: "plan-payment-#{payment.id}-try-#{payment.tries + 1}" }
        )
        return failed!(payment, "The bank needs #{plan.name.presence || 'the cardholder'} to confirm the payment.") unless intent.status == "succeeded"

        purchase.update!(stripe_payment_intent_id: intent.id)
        TicketPurchaseSettlement.settle!(purchase, payment_intent_id: intent.id, charge_id: intent.latest_charge, amount_cents: intent.amount)
        paid!(payment, donation.reload, intent)
      rescue Stripe::CardError => e
        failed!(payment, e.message)
      end

      # Stop giving monthly. Everything already given stays given.
      def stop!(plan, by: nil, notify: true)
        return plan unless plan.status.in?(%w[pending active])

        plan.transaction do
          plan.update!(status: "stopped", stopped_at: Time.current, stopped_by_id: by&.id)
          plan.payments.open.each { |payment| cancel_payment!(payment) }
        end
        SavedCards.forget_if_unused!(plan.patron)
        TicketMonthlyGiftMailer.stopped(plan).deliver_later if notify && plan.email.present?
        plan
      end

      # The receipt for one month's gift, with the way to stop.
      def receipt!(plan, donation)
        return if donation.donor_email.blank?

        TicketMonthlyGiftMailer.receipt(plan, donation).deliver_later
        donation.update_columns(receipt_sent_at: Time.current)
      end

      # The day the month after this one is due: the same day of the month
      # as the first gift, or a shorter month's last day.
      def due_after(plan, payment)
        plan.payments.first.due_on >> payment.position
      end

      private

      def taking_donations?(organization)
        profile = TicketingProfile.for(organization)
        profile.enabled? && profile.donations_enabled? && offered?(organization)
      end

      # This month's donation: the one from an earlier try while its
      # checkout is still open, or a new one like the first.
      def donation_for(payment, plan)
        made = payment.made
        return made if made.is_a?(TicketDonation) && made.pending? && made.ticket_purchase&.pending? && !made.ticket_purchase.hold_expired?

        first = plan.payments.first.made
        organization = plan.organization
        settings = DonationSettings.for_organization(organization)
        # A campaign that ended since takes nothing more; the gift goes to the organization.
        campaign = first.donation_campaign if first.donation_campaign&.taking_donations?
        purchase = nil
        ActiveRecord::Base.transaction do
          purchase = TicketPurchase.create!(organization: organization, channel: "online", expires_at: Donations::PAGE_HOLD.from_now)
          donation = purchase.ticket_donations.create!(organization: organization, channel: "page", amount_cents: first.amount_cents,
                                                       donation_campaign: campaign, fund: campaign&.fund, donor_name: plan.name, donor_email: plan.email,
                                                       fees_covered: first.fees_covered, cover_rounding: first.cover_rounding, tax_receipt: settings.tax_receipts?,
                                                       thank_you_declined: first.thank_you_declined)
          purchase.price!
          # Never more or less than the amount agreed to: if the fees moved
          # since, the whole of it is the gift.
          if donation.reload.total_cents != plan.amount_cents
            donation.update!(amount_cents: plan.amount_cents, fees_covered: false)
            purchase.price!
          end
          payment.update!(made: donation)
        end
        payment.made
      end

      def money_of(donation)
        { amount_cents: donation.total_cents, platform_fee_cents: donation.platform_fee_cents, processing_cents: donation.processing_cents,
          total_cents: donation.total_cents, org_net_cents: donation.org_net_cents, stripe_fee_cents: donation.stripe_fee_cents }
      end

      def paid!(payment, donation, intent)
        plan = payment.plan
        plan.transaction do
          payment.update!(status: "paid", paid_at: Time.current, stripe_payment_intent_id: intent.id, stripe_charge_id: charge_id(intent),
                          tries: payment.tries + 1, last_tried_at: Time.current, failure: nil, **money_of(donation))
          plan.update!(next_due_on: due_after(plan, payment))
          plan.payments.create!(organization: plan.organization, position: payment.position + 1, due_on: plan.next_due_on, amount_cents: plan.amount_cents)
        end
        payment
      end

      def charge_id(intent)
        charge = intent.latest_charge
        charge.respond_to?(:id) ? charge.id : charge
      end

      def failed!(payment, reason)
        plan = payment.plan
        payment.update!(status: "failed", tries: payment.tries + 1, last_tried_at: Time.current, failure: reason.to_s.first(250))
        # The month's donation wasn't given: the next try makes its own.
        forget_gift!(payment)
        last = payment.tries >= TicketPlanPayment::MAX_TRIES
        if last
          plan.update!(status: "ended_unpaid", stopped_at: Time.current)
          cancel_payment!(payment, keep_failure: true)
          SavedCards.forget_if_unused!(plan.patron)
        end
        TicketMonthlyGiftMailer.failed(plan, payment, last: last).deliver_later if plan.email.present?
        payment
      end

      # The organization stopped taking donations: nothing is charged, and
      # the donor is notified.
      def end_plan!(plan, payment)
        stop!(plan, notify: false)
        TicketMonthlyGiftMailer.ended(plan).deliver_later if plan.email.present?
        payment
      end

      # The card couldn't be kept: this gift stands, and nothing repeats.
      def give_up!(plan, donation)
        plan.update!(status: "stopped", stopped_at: Time.current)
        plan.payments.open.each { |payment| payment.update!(status: payment.made_id == donation&.id ? "paid" : "canceled") }
        if donation&.donor_email.present?
          TicketDonationMailer.thank_you(donation).deliver_later
          donation.update_columns(receipt_sent_at: Time.current)
          TicketMonthlyGiftMailer.not_saved(plan).deliver_later
        end
        nil
      end

      def cancel_payment!(payment, keep_failure: false)
        payment.update!(status: "canceled", failure: keep_failure ? payment.failure : nil)
        forget_gift!(payment)
      end

      # A donation that was made for a month and never given.
      def forget_gift!(payment)
        made = payment.made
        made.ticket_purchase.expire! if made.is_a?(TicketDonation) && made.pending? && made.ticket_purchase&.pending?
      end

      # Checkouts that chose Give monthly and were never paid.
      def forget_unpaid!
        TicketPaymentPlan.where(kind: KIND, status: "pending").where(created_at: ...FORGET_AFTER.ago).find_each do |plan|
          plan.destroy! unless plan.payments.any? { |payment| payment.made.is_a?(TicketDonation) && payment.made.was_given? }
        end
      end
    end
  end
end
