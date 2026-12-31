# frozen_string_literal: true

# Lets an organization connect the bank account (ACH) or card it will fund
# payout runs from. Uses a Stripe Checkout Session in `setup` mode to collect
# the payment method + mandate, attaches it to the org's Stripe customer as the
# default, and remembers it so PayoutBatchService#fund! can charge it
# off-session.
class PayoutFundingService
  class Error < StandardError; end

  def initialize(organization)
    @organization = organization
  end

  # The Stripe payment-method configuration that allows ACH debits. Stripe
  # manages payment methods from the Dashboard now (API version
  # 2026-09-30.endive dropped `payment_method_types` for
  # `allowed_payment_method_types`), and the Default configuration
  # keeps bank debit OFF so ticket buyers never see it — so everything that
  # debits an org's bank (funding a run, a balance top-up, connecting the
  # bank) passes the configuration that has it on. Found by what it allows,
  # not by name, so the Dashboard can rename it. nil = none set up yet.
  def self.ach_configuration_id
    Rails.cache.fetch("stripe/ach_payment_method_configuration", expires_in: 1.hour, skip_nil: true) do
      configs = Stripe::PaymentMethodConfiguration.list(limit: 100).data.select do |c|
        c.active && c.respond_to?(:us_bank_account) && c.us_bank_account&.display_preference&.value == "on"
      end
      (configs.reject(&:is_default).first || configs.first)&.id
    end
  rescue Stripe::StripeError
    nil
  end

  # Params that pick the ACH-enabled configuration for a PaymentIntent or
  # Checkout Session — empty when none exists, so Stripe falls back to the
  # account's Default configuration (and ACH fails loudly rather than silently).
  def self.ach_configuration_params
    { payment_method_configuration: ach_configuration_id }.compact
  end

  # Hosted Checkout URL to collect a funding source.
  def setup_session_url(success_url:, cancel_url:)
    ensure_customer!
    # Bank accounts (ACH) only — we don't fund payouts from cards. The
    # ACH configuration does that under Dashboard-managed payment methods;
    # without one, ask for the type outright.
    only_bank = self.class.ach_configuration_params.presence || { allowed_payment_method_types: %w[us_bank_account] }
    # Stripe needs the currency on a setup session that names no payment
    # method types ("Missing required param: currency" without it).
    Stripe::Checkout::Session.create(
      mode: "setup",
      currency: "usd",
      customer: @organization.stripe_customer_id,
      **only_bank,
      success_url: success_url,
      cancel_url: cancel_url,
      metadata: { organization_id: @organization.id, purpose: "payout_funding" }
    ).url
  rescue Stripe::StripeError => e
    raise Error, e.message
  end

  # After the org returns from Checkout, read the set-up payment method and
  # store it for funding runs.
  def save_from_session!(session_id)
    session = Stripe::Checkout::Session.retrieve(id: session_id, expand: [ "setup_intent" ])
    pm_id = session.setup_intent&.payment_method
    raise Error, "No payment method was set up." if pm_id.blank?

    payment_method = Stripe::PaymentMethod.retrieve(pm_id)
    # One account (Tim, 2026-12-30): the bank that funds payout runs is also
    # what the organization's bills are paid from.
    Stripe::Customer.update(@organization.stripe_customer_id, invoice_settings: { default_payment_method: pm_id })

    @organization.update!(
      funding_payment_method_id: pm_id,
      funding_payment_method_type: payment_method.type,
      funding_payment_method_label: label_for(payment_method)
    )
  rescue Stripe::StripeError => e
    raise Error, e.message
  end

  # What the organization's bills are paid from right now (a payment method
  # id), or nil.
  def billing_payment_method_id
    return if @organization.stripe_customer_id.blank?

    default = Stripe::Customer.retrieve(@organization.stripe_customer_id).invoice_settings&.default_payment_method
    default.respond_to?(:id) ? default.id : default.presence
  rescue Stripe::StripeError
    nil
  end

  # One account, the other way: the bank someone just chose for the
  # organization's bills (the Payment method button) funds its payout runs
  # too. Only a bank account can fund a run, so a card chosen for bills
  # leaves the funding bank as it is. True when the funding bank changed.
  def follow_billing!(pm_id)
    return false if pm_id.blank? || pm_id == @organization.funding_payment_method_id

    payment_method = Stripe::PaymentMethod.retrieve(pm_id)
    return false unless payment_method.type == "us_bank_account"

    @organization.update!(
      funding_payment_method_id: pm_id,
      funding_payment_method_type: payment_method.type,
      funding_payment_method_label: label_for(payment_method)
    )
    true
  rescue Stripe::StripeError => e
    raise Error, e.message
  end

  def remove!
    @organization.update!(
      funding_payment_method_id: nil,
      funding_payment_method_type: nil,
      funding_payment_method_label: nil
    )
  end

  private

  def ensure_customer!
    return if @organization.stripe_customer_id.present?

    customer = Stripe::Customer.create(name: @organization.name, metadata: { organization_id: @organization.id })
    @organization.update!(stripe_customer_id: customer.id)
  end

  def label_for(payment_method)
    case payment_method.type
    when "us_bank_account"
      bank = payment_method.us_bank_account
      "#{bank.bank_name.presence || 'Bank'} •••• #{bank.last4}"
    when "card"
      card = payment_method.card
      "#{card.brand.to_s.titleize} •••• #{card.last4}"
    else
      payment_method.type.to_s.titleize
    end
  end
end
