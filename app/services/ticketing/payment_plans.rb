# frozen_string_literal: true

module Ticketing
  # Renewing a membership on the member's card, and a membership paid
  # monthly (the 1.7 plan's §7). Both are one thing: when the term a member
  # paid for ends, the next term is a new membership, charged to the saved
  # card, settled and posted the way any membership sale is. Paid monthly,
  # the term is one month at a twelfth (or whichever share) of the price.
  #
  # Nothing is owed. A member stops any time and keeps what they paid for.
  class PaymentPlans
    class Error < StandardError; end

    # Days before a renewal that its reminders go, by the level's term.
    def self.reminder_days(level)
      if level.period_months >= 12 then [ 40, 14 ]
      elsif level.period_months >= 2 then [ 7 ]
      else []
      end
    end

    # What this level's checkout offers, given what the settings page allows.
    def self.renew?(level, profile = TicketingProfile.for(level.organization))
      profile.members_renew_on_card && level.renews_on_card && level.price_cents.positive? && Patrons.for?(level.organization)
    end

    def self.monthly?(level, profile = TicketingProfile.for(level.organization))
      profile.members_pay_monthly && level.pays_monthly && level.period_months >= 2 && level.price_cents.positive? && Patrons.for?(level.organization)
    end

    def self.monthly_cents(level)
      (level.price_cents / level.period_months.to_f).round
    end

    # "each year", "every 3 months", "each month"
    def self.each_words(months)
      case months
      when 12 then "each year"
      when 1 then "each month"
      else "every #{months} months"
      end
    end

    def self.money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)

    # The words beside the unchecked box, which are also the proof kept.
    def self.renew_words(membership, total_cents)
      "Renew automatically #{each_words(membership.level.period_months)}. On #{(membership.ends_on + 1).strftime('%B %-d, %Y')}, we'll charge #{money(total_cents)} " \
        "to the card I pay with today, unless I stop it first. I can stop it any time from my account."
    end

    def self.monthly_words(membership, total_cents)
      "Charge my card each month. #{money(total_cents)} today, then #{money(total_cents)} on the #{membership.starts_on.day.ordinalize} of each month " \
        "to the card I pay with today, until I stop. I can stop any time from my account."
    end

    # The checkout's choice between the term in full and monthly: the
    # pending membership is priced again.
    def self.price_as!(purchase, membership, mode)
      level = membership.level
      monthly = mode == "monthly" && monthly?(level)
      months = monthly ? 1 : level.period_months
      membership.update!(pay_mode: monthly ? "monthly" : "full", monthly_cents: (monthly_cents(level) if monthly),
                         price_cents: monthly ? monthly_cents(level) : level.price_cents,
                         ends_on: membership.starts_on + months.months - 1.day)
      purchase.price!
    end

    # At Pay: what the buyer checked. Returns an error's words, or nil.
    def self.choose!(purchase, membership, renew:, monthly_ok:, request: nil)
      level = membership.level
      monthly = membership.pay_mode == "monthly"
      return "Check the box to pay monthly, or choose to pay for #{level.period_words}." if monthly && !monthly_ok

      renews = monthly || (renew && renew?(level))
      TicketPaymentPlan.for_membership(membership).where(status: "pending").destroy_all
      membership.update!(renews: renews)
      return nil unless renews

      words = monthly ? monthly_words(membership, purchase.total_cents) : renew_words(membership, purchase.total_cents)
      TicketPaymentPlan.create!(organization: membership.organization, subject: membership, status: "pending",
                                kind: monthly ? "membership_monthly" : "membership_renewal",
                                email: membership.holder_email, name: membership.holder_name, amount_cents: purchase.total_cents,
                                consent: { words: words, at: Time.current.iso8601, ip: request&.remote_ip, browser: request&.user_agent.to_s.first(300),
                                           email: membership.holder_email, name: membership.holder_name })
      nil
    end

    # The membership is paid: its plan starts, with the card it was paid with.
    def self.activate!(membership, payment_intent_id)
      plan = TicketPaymentPlan.for_membership(membership).find_by(status: "pending")
      return unless plan

      patron = membership.patron || Patrons.attach!(membership.organization, email: membership.holder_email, name: membership.holder_name)
      return give_up!(plan, membership) unless patron && payment_intent_id.present?

      SavedCards.remember_from_intent!(patron, payment_intent_id)
      return give_up!(plan, membership) if patron.card_payment_method_id.blank?

      plan.update!(status: "active", patron: patron, next_due_on: membership.ends_on + 1, amount_cents: membership.total_cents,
                   consent: plan.consent.merge("card" => SavedCards.words(patron)))
      plan.payments.create!(organization: plan.organization, position: 1, due_on: plan.next_due_on, amount_cents: membership.total_cents)
      membership.update!(paid_through: membership.ends_on)
      plan
    rescue Stripe::StripeError => e
      Rails.logger.error("[PaymentPlans] membership #{membership.id}: couldn't keep the card: #{e.message}")
      give_up!(plan, membership)
    end

    # The card couldn't be kept, so nothing renews; the member is notified.
    def self.give_up!(plan, membership)
      plan.update!(status: "stopped", stopped_at: Time.current)
      membership.update!(renews: false)
      TicketPlanMailer.not_saved(plan).deliver_later if plan.email.present?
      nil
    end

    # Stop renewing, or stop paying monthly. The member keeps what's paid for.
    def self.stop!(plan, by: nil, notify: true)
      return plan unless plan.status.in?(%w[pending active])

      plan.transaction do
        plan.update!(status: "stopped", stopped_at: Time.current, stopped_by_id: by&.id)
        plan.payments.open.each { |payment| cancel_payment!(payment) }
        plan.subject.update!(renews: false, renew_stopped_at: Time.current) if plan.subject.is_a?(TicketMembership)
      end
      SavedCards.forget_if_unused!(plan.patron)
      TicketPlanMailer.stopped(plan).deliver_later if notify && plan.email.present?
      plan
    end

    # Daily: reminders before a renewal, then every payment that's due, or
    # due another try.
    def self.run!(today = Date.current)
      remind!(today)
      TicketPlanPayment.open.where("due_on <= ?", today).includes(:ticket_payment_plan).find_each do |payment|
        next unless payment.plan.active? && payment.plan.kind.in?(%w[membership_renewal membership_monthly]) && payment.try_now?(today)

        charge!(payment, today: today)
      rescue StandardError => e
        Rails.logger.error("[PaymentPlans] payment #{payment.id}: #{e.class}: #{e.message}")
      end
    end

    def self.remind!(today = Date.current)
      TicketPaymentPlan.active.where(kind: "membership_renewal").includes(:payments, :subject).find_each do |plan|
        payment = plan.next_payment
        membership = plan.subject
        next unless payment && payment.status == "due" && membership.is_a?(TicketMembership) && plan.email.present?

        days = (payment.due_on - today).to_i
        due = reminder_days(membership.level).count { |before| days <= before }
        next if days < 1 || payment.reminders >= due

        payment.update!(reminders: due)
        TicketPlanMailer.reminder(plan, payment, price_now(membership.level, plan)).deliver_later
      end
    end

    # What the next term costs today, all in (for the reminder: a price
    # rise is in it).
    def self.price_now(level, plan)
      price = plan.monthly? ? monthly_cents(level) : level.price_cents
      last = plan.subject
      return plan.amount_cents if last.is_a?(TicketMembership) && last.price_cents == price

      fee_mode = TicketingProfile.for(level.organization).default_fee_mode.presence || "buyer"
      TicketPricing.quote(items: [ { price_cents: price, discount_cents: 0, tax_cents: 0 } ], fee_mode: fee_mode).total_cents
    end

    # One try at one payment: the next term as a membership of its own,
    # charged to the saved card with the buyer away.
    def self.charge!(payment, today: Date.current)
      plan = payment.plan
      old = plan.subject
      patron = plan.patron
      level = old.level
      return end_plan!(plan, payment, "level") unless level.status == "on_sale"
      return failed!(payment, "No card is saved.") if patron&.card_payment_method_id.blank? || patron.stripe_customer_id.blank?

      membership = membership_for(payment, plan, old)
      purchase = membership.ticket_purchase
      # A price rise needs the box checked again: nothing is charged.
      if purchase.total_cents > plan.amount_cents
        purchase.expire!
        return end_plan!(plan, payment, "price", new_total: purchase.total_cents)
      end

      payment.update!(amount_cents: purchase.total_cents, tax_cents: membership.tax_cents, tax_lines: membership.tax_lines,
                      platform_fee_cents: membership.platform_fee_cents, processing_cents: membership.processing_cents,
                      buyer_fee_cents: membership.buyer_fee_cents, total_cents: membership.total_cents, org_net_cents: membership.org_net_cents)
      intent = Stripe::PaymentIntent.create(
        { amount: purchase.total_cents, currency: "usd", customer: patron.stripe_customer_id, payment_method: patron.card_payment_method_id,
          confirm: true, off_session: true,
          description: "#{level.name} membership · #{plan.organization.name}".first(250),
          metadata: { type: "ticket_purchase", ticket_purchase_id: purchase.id, organization_id: plan.organization_id,
                      ticket_membership_level_id: level.id, ticket_plan_payment_id: payment.id },
          transfer_group: "org_#{plan.organization_id}", **StatementDescriptor.params_for(plan.organization) },
        { idempotency_key: "plan-payment-#{payment.id}-try-#{payment.tries + 1}" }
      )
      return failed!(payment, "The bank needs #{plan.name.presence || 'the cardholder'} to confirm the payment.") unless intent.status == "succeeded"

      purchase.update!(stripe_payment_intent_id: intent.id)
      TicketPurchaseSettlement.settle!(purchase, payment_intent_id: intent.id, charge_id: intent.latest_charge, amount_cents: intent.amount)
      paid!(payment, membership.reload, intent)
    rescue Stripe::CardError => e
      failed!(payment, e.message)
    end

    # The membership this payment pays for: the one from an earlier try
    # while its checkout is still open, or a new one.
    def self.membership_for(payment, plan, old)
      made = payment.made
      return made if made.is_a?(TicketMembership) && made.status == "pending" && made.ticket_purchase&.pending? && !made.ticket_purchase.hold_expired?

      level = old.level
      purchase = Memberships.start!(level: level, renewed_from: old, months: (1 if plan.monthly?), price_cents: (monthly_cents(level) if plan.monthly?))
      membership = purchase.ticket_memberships.first
      membership.update!(pay_mode: plan.monthly? ? "monthly" : "full", monthly_cents: (membership.price_cents if plan.monthly?), renews: true)
      payment.update!(made: membership)
      membership
    end

    def self.paid!(payment, membership, intent)
      plan = payment.plan
      plan.transaction do
        payment.update!(status: "paid", paid_at: Time.current, stripe_payment_intent_id: intent.id, stripe_charge_id: intent.latest_charge,
                        tries: payment.tries + 1, last_tried_at: Time.current, failure: nil, stripe_fee_cents: membership.stripe_fee_cents)
        membership.update!(paid_through: membership.ends_on)
        plan.update!(subject: membership, next_due_on: membership.ends_on + 1)
        plan.payments.create!(organization: plan.organization, position: payment.position + 1, due_on: plan.next_due_on, amount_cents: plan.amount_cents)
      end
      TicketPlanMailer.receipt(plan, payment).deliver_later if plan.email.present?
      payment
    end

    def self.failed!(payment, reason)
      plan = payment.plan
      payment.update!(status: "failed", tries: payment.tries + 1, last_tried_at: Time.current, failure: reason.to_s.first(250))
      last = payment.tries >= TicketPlanPayment::MAX_TRIES
      if last
        plan.update!(status: "ended_unpaid", stopped_at: Time.current)
        cancel_payment!(payment, keep_failure: true)
        plan.subject.update!(renews: false) if plan.subject.is_a?(TicketMembership)
        SavedCards.forget_if_unused!(plan.patron)
      end
      TicketPlanMailer.failed(plan, payment, last: last).deliver_later if plan.email.present?
      payment
    end

    # The plan ends with nothing charged: the level is no longer sold, or
    # its price went up.
    def self.end_plan!(plan, payment, reason, new_total: nil)
      stop!(plan, notify: false)
      cancel_payment!(payment)
      TicketPlanMailer.ended(plan, reason, new_total).deliver_later if plan.email.present?
      payment
    end

    def self.cancel_payment!(payment, keep_failure: false)
      payment.update!(status: "canceled", failure: keep_failure ? payment.failure : nil)
      made = payment.made
      made.ticket_purchase.expire! if made.is_a?(TicketMembership) && made.status == "pending" && made.ticket_purchase&.pending?
    end

    # When this member first joined: the start of the first term in the
    # line of renewals.
    def self.member_since(membership)
      first = membership
      60.times { first.renewed_from ? first = first.renewed_from : break }
      first.starts_on
    end

    private_class_method :membership_for, :paid!, :failed!, :end_plan!, :cancel_payment!, :give_up!
  end
end
