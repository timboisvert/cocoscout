# frozen_string_literal: true

module Ticketing
  # A subscriber's card kept to renew next season with one button (the 1.7
  # plan's §7: "Seasons never renew by themselves"). Saving the card is
  # offered at a season's checkout, unchecked. Next season's invitation then
  # has one button, "Renew with the Visa ending 4242: $240", and the
  # subscriber isn't charged unless they use it.
  #
  # What was agreed to is a TicketPaymentPlan of kind "season_card" on the
  # subscription: it has no payments and nothing ever charges it by itself.
  # It keeps the card on the patron (SavedCards forgets a card no plan uses).
  class SeasonCards
    class Error < StandardError; end

    KIND = "season_card"
    WORDS = "Save my card to renew next season with one button. I'm not charged unless I renew, and I can remove the card any time from my account."

    def self.money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)

    def self.plans = TicketPaymentPlan.where(kind: KIND)

    # A season's checkout offers the box: a series or a subscription whose
    # subscribers choose their dates, at an organization with patrons.
    def self.offered?(purchase)
      purchase.ticket_subscriptions.any? && purchase.card_cents.positive? && Patrons.for?(purchase.organization)
    end

    def self.chosen?(purchase) = plans.where(subject: purchase.ticket_subscriptions.to_a, status: "pending").exists?

    # At Pay: the box, checked or not. The words are kept as the proof.
    def self.choose!(purchase, save:, email:, name:, request: nil)
      subscription = purchase.ticket_subscriptions.first
      return unless subscription

      plans.where(subject: subscription, status: "pending").destroy_all
      return unless save && offered?(purchase)

      TicketPaymentPlan.create!(organization: purchase.organization, subject: subscription, kind: KIND, status: "pending", email: email, name: name,
                                consent: { "words" => WORDS, "at" => Time.current.iso8601, "ip" => request&.remote_ip, "browser" => request&.user_agent.to_s.first(300),
                                           "email" => email, "name" => name })
    end

    # The card is saved as it pays.
    def self.intent_params(purchase, email:, name:)
      return {} unless chosen?(purchase)

      patron = Patrons.attach!(purchase.organization, email: email, name: name)
      patron ? { customer: SavedCards.customer_for!(patron), setup_future_usage: "off_session" } : {}
    end

    # The season is paid for (or its first payment is): the card it was paid
    # with is kept when the box was checked, and a card saved last season
    # comes along to the new season's subscription.
    def self.activate!(purchase, payment_intent_id)
      purchase.ticket_subscriptions.each do |subscription|
        keep!(subscription, payment_intent_id)
        carry_over!(subscription.renewed_from, subscription) if subscription.renewed_from
      end
    end

    def self.keep!(subscription, payment_intent_id)
      plan = plans.find_by(subject: subscription, status: "pending")
      return unless plan

      patron = Patrons.attach!(plan.organization, email: plan.email, name: plan.name)
      SavedCards.remember_from_intent!(patron, payment_intent_id) if patron && payment_intent_id.present?
      if patron&.card_payment_method_id.present?
        plan.update!(status: "active", patron: patron, consent: plan.consent.merge("card" => SavedCards.words(patron)))
      else
        plan.update!(status: "stopped", stopped_at: Time.current)
      end
    rescue Stripe::StripeError => e
      Rails.logger.error("[SeasonCards] subscription #{subscription.id}: couldn't keep the card: #{e.message}")
      plan.update!(status: "stopped", stopped_at: Time.current)
    end

    # The saved card a subscriber can renew with, or nil.
    def self.plan_for(subscription)
      plan = plans.active.includes(:patron).find_by(subject: subscription)
      plan if plan&.patron&.card_payment_method_id.present? && plan.patron.stripe_customer_id.present?
    end

    # A renewal carries the saved card on to the new season's subscription,
    # unless the subscriber saved one again as they renewed.
    def self.carry_over!(old, subscription)
      earlier = plans.active.where(subject: old)
      if plans.active.where(subject: subscription).exists?
        earlier.update_all(status: "stopped", stopped_at: Time.current, updated_at: Time.current)
      else
        earlier.update_all(subject_id: subscription.id, updated_at: Time.current)
      end
    end

    # Remove the card: from Your account.
    def self.remove!(plan, by: nil)
      return plan unless plan.status.in?(%w[pending active])

      plan.update!(status: "stopped", stopped_at: Time.current, stopped_by_id: by&.id)
      SavedCards.forget_if_unused!(plan.patron)
      plan
    end

    # The one button: the renewal's checkout is held, its details are the
    # subscriber's, and the saved card pays all of it now. Returns the new
    # season's subscription. Nothing is charged unless this is called.
    # expected_cents: what the button said; a price that moved since is
    # never charged.
    def self.renew!(subscription, plan, expected_cents:, request: nil)
      raise Error, "This renewal isn't open." unless subscription.renewable?
      raise Error, "No card is saved. Renew with another card." unless plan && plan.subject == subscription

      purchase = start!(subscription, request)
      unless purchase.card_cents == expected_cents.to_i
        purchase.expire!
        raise Error, "The price is now #{money(purchase.card_cents)}. Nothing was charged. Check it below, then renew."
      end
      patron = plan.patron
      intent = Stripe::PaymentIntent.create(
        { amount: purchase.card_cents, currency: "usd", customer: patron.stripe_customer_id, payment_method: patron.card_payment_method_id,
          confirm: true, off_session: true,
          description: "#{subscription.renewal_pass.name} · #{subscription.organization.name}".first(250),
          metadata: { type: "ticket_purchase", ticket_purchase_id: purchase.id, organization_id: purchase.organization_id, ticket_pass_id: subscription.renewal_pass_id },
          transfer_group: "org_#{purchase.organization_id}", **StatementDescriptor.params_for(subscription.organization) },
        { idempotency_key: "season-renewal-#{purchase.id}-#{purchase.card_cents}" }
      )
      unless intent.status == "succeeded"
        purchase.expire!
        raise Error, "Your bank needs you to confirm this payment. Renew with another card, or change your card from your account."
      end

      (purchase.primary_order || purchase).update!(stripe_payment_intent_id: intent.id)
      purchase.update!(stripe_payment_intent_id: intent.id)
      charge = intent.latest_charge
      TicketPurchaseSettlement.settle!(purchase, payment_intent_id: intent.id, charge_id: charge.respond_to?(:id) ? charge.id : charge, amount_cents: intent.amount)
      renewed = purchase.ticket_subscriptions.first
      raise Error, "Your seats were taken while you were paying, so the payment was refunded and nothing was renewed." unless purchase.reload.paid?

      renewed
    rescue Stripe::CardError => e
      purchase&.expire! if purchase&.pending?
      raise Error, "That payment didn't go through: #{e.message} Renew with another card, or change your card from your account."
    end

    # What the button charges: the renewal's own checkout, priced and then
    # undone, so the button says exactly what the card would pay and
    # nothing is held by looking.
    def self.price_cents(subscription)
      cents = nil
      ActiveRecord::Base.transaction(requires_new: true) do
        cents = start!(subscription, nil).card_cents
        raise ActiveRecord::Rollback
      end
      cents&.positive? ? cents : nil
    rescue Error
      nil
    end

    def self.start!(subscription, request)
      pass = subscription.renewal_pass
      email = subscription.buyer_email
      name = subscription.buyer_name
      if subscription.chooses_dates?
        purchase = Subscriptions.start_choice!(pass: pass, zone: subscription.zone_name, quantity: subscription.quantity, renewing: subscription)
        purchase.ticket_pass_holdings.each { |holding| holding.update!(holder_name: name, holder_email: email) }
        return purchase
      end

      order = TicketCheckout.start_pass!(pass: pass, series: subscription.renewal_series, quantity: subscription.quantity, renewing: subscription,
                                         client_ip: request&.remote_ip, referrer: request&.referer)
      purchase = order.ticket_purchase
      purchase.ticket_orders.update_all(buyer_name: name, buyer_email: email, updated_at: Time.current)
      purchase
    rescue TicketCheckout::Error, Subscriptions::Error => e
      raise Error, e.message
    end

    private_class_method :start!, :keep!, :carry_over!
  end
end
