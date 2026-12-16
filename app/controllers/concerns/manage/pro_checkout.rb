# frozen_string_literal: true

module Manage
  # Starting Pro: the payment page for a plan, from Billing & Plan
  # (Manage::BillingController) and from a first setup's "Put it on sale"
  # (Manage::ProducerSetupController). The controller sets @organization.
  module ProCheckout
    extend ActiveSupport::Concern

    private

    # back_to: the address someone who leaves the payment page without paying
    # comes back to, and where a problem is said.
    def start_checkout(interval, back_to: section_manage_organization_url(@organization, section: "billing"))
      monthly = interval.to_s.in?(%w[month monthly])
      # Monthly Pro has no price of its own (it's a line on the monthly bill);
      # only the yearly plan needs one.
      price_id = SubscriptionPlan.price_id(interval) unless monthly

      if !monthly && price_id.blank?
        redirect_to back_to, alert: "That plan isn't available right now."
        return
      end

      ensure_stripe_customer!
      success_url = manage_billing_success_url + "?session_id={CHECKOUT_SESSION_ID}"

      # Monthly: Pro goes on the one monthly bill with the usage, so checkout
      # only saves the card or bank that bill is paid from (ProMonthlyStart).
      if monthly
        session = Stripe::Checkout::Session.create(ProMonthlyStart.session_params(@organization, success_url: success_url, cancel_url: back_to))
        redirect_to session.url, allow_other_host: true
        return
      end

      # Annual: the Pro plan on its own, paid once a year; usage still comes on
      # the monthly bill (StaffMeterService). Still on a comp, the first year
      # starts when the comp ends.
      subscription_data = { metadata: { organization_id: @organization.id } }
      comp_end = @organization.comped_indefinitely? ? nil : @organization.comped_until
      subscription_data[:trial_end] = comp_end.to_i if comp_end && comp_end > 3.days.from_now
      session = Stripe::Checkout::Session.create(
        mode: "subscription",
        customer: @organization.stripe_customer_id,
        line_items: [ { price: price_id, quantity: 1 } ],
        success_url: success_url,
        cancel_url: back_to,
        metadata: { organization_id: @organization.id },
        subscription_data: subscription_data
      )

      redirect_to session.url, allow_other_host: true
    rescue Stripe::StripeError => e
      Rails.logger.error "Stripe subscription checkout failed for org #{@organization.id}: #{e.message}"
      redirect_to back_to, alert: "Unable to connect to our payment processor. Please try again."
    end

    def ensure_stripe_customer!
      return if @organization.stripe_customer_id.present?

      customer = Stripe::Customer.create(
        name: @organization.name,
        email: Current.user.email_address,
        metadata: { organization_id: @organization.id }
      )
      @organization.update!(stripe_customer_id: customer.id)
    end
  end
end
