# frozen_string_literal: true

module Ticketing
  # A buyer's saved card (the 1.7 plan's §7): a customer record with the
  # card processor per patron per organization, made only when the buyer
  # chooses to renew on their card, to pay monthly or over time, or to give
  # monthly. Never the organization's own customer record, which pays for
  # Pro, payout funding, and email credits.
  class SavedCards
    class Error < StandardError; end

    def self.customer_for!(patron)
      return patron.stripe_customer_id if patron.stripe_customer_id.present?

      customer = Stripe::Customer.create(
        { email: patron.primary_email, name: patron.name.presence,
          description: "A buyer at #{patron.organization.name}".first(250),
          metadata: { type: "patron", patron_id: patron.id, organization_id: patron.organization_id } }.compact,
        { idempotency_key: "patron-customer-#{patron.id}" }
      )
      patron.update!(stripe_customer_id: customer.id)
      customer.id
    end

    # Keeps the card a payment was made with.
    def self.remember_from_intent!(patron, payment_intent_id)
      intent = Stripe::PaymentIntent.retrieve(payment_intent_id)
      remember!(patron, intent.payment_method) if intent.payment_method.present?
    end

    def self.remember!(patron, payment_method_id)
      method = Stripe::PaymentMethod.retrieve(payment_method_id)
      card = method.respond_to?(:card) ? method.card : nil
      old = patron.card_payment_method_id
      patron.update!(card_payment_method_id: method.id, card_brand: card&.brand, card_last4: card&.last4)
      detach(old) if old.present? && old != method.id
      patron
    end

    # The card is removed when there's nothing left to charge.
    def self.forget_if_unused!(patron)
      return if patron.nil? || patron.card_payment_method_id.blank?
      return if TicketPaymentPlan.where(patron_id: patron.id, status: %w[pending active]).exists?

      detach(patron.card_payment_method_id)
      patron.update!(card_payment_method_id: nil, card_brand: nil, card_last4: nil)
    end

    # Changing the card: the card processor's own page, which comes back
    # with the new card saved to the patron's customer record.
    def self.change_session!(patron, success_url:, cancel_url:)
      Stripe::Checkout::Session.create(mode: "setup", customer: customer_for!(patron), currency: "usd",
                                       success_url: success_url, cancel_url: cancel_url,
                                       metadata: { type: "patron_card", patron_id: patron.id, organization_id: patron.organization_id })
    end

    def self.finish_change!(patron, session_id)
      session = Stripe::Checkout::Session.retrieve({ id: session_id, expand: [ "setup_intent" ] })
      raise Error, "That card wasn't saved." unless session.customer == patron.stripe_customer_id && session.setup_intent&.status == "succeeded"

      remember!(patron, session.setup_intent.payment_method)
    end

    BRANDS = { "visa" => "Visa", "mastercard" => "Mastercard", "amex" => "American Express", "discover" => "Discover", "diners" => "Diners Club", "jcb" => "JCB",
               "unionpay" => "UnionPay" }.freeze

    # "the Visa ending 4242", or "the card you saved".
    def self.words(patron)
      return "the card you saved" if patron.nil? || patron.card_last4.blank?

      "the #{BRANDS[patron.card_brand] || 'card'} ending #{patron.card_last4}"
    end

    def self.detach(payment_method_id)
      Stripe::PaymentMethod.detach(payment_method_id)
    rescue Stripe::StripeError => e
      Rails.logger.warn("[SavedCards] couldn't remove #{payment_method_id}: #{e.message}")
    end
    private_class_method :detach
  end
end
