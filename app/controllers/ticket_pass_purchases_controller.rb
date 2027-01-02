# frozen_string_literal: true

# Paying for credit passes (punch cards, season passes): no show yet, so no
# seats and no ticket order; the checkout is the purchase itself, at
# /tickets/pass-checkout/<token>. Same Payment Element and rules as tickets
# (TicketCheckoutsController); paid, the buyer lands on their pass's page.
class TicketPassPurchasesController < ApplicationController
  include TicketingEmbeddable
  include PaysOverTime

  allow_unauthenticated_access
  skip_forgery_protection only: :pay

  before_action :set_purchase
  helper_method :superadmin_viewer?

  def show
    # Paid over time, the pass is the holder's from the first payment.
    return redirect_to(holding_path) if @purchase.paid? || paying_over_time?(@purchase)

    @expired = @purchase.status != "pending" || @purchase.hold_expired?
    return if @expired || chose_way_to_pay?(@purchase, tickets_pass_purchase_path(token: @purchase.token, **embed_params))

    load_ways_to_pay(@purchase)
  end

  def pay
    return render(json: { redirect: holding_path }) if @purchase.paid? || paying_over_time?(@purchase)
    return render(json: { error: "This checkout ran out. Please start again." }, status: :unprocessable_content) if @purchase.status != "pending" || @purchase.hold_expired?
    return render(json: { error: "Please check your details and try again." }, status: :unprocessable_content) unless human_pace?

    name = params[:buyer_name].to_s.squish
    email = params[:buyer_email].to_s.strip.downcase
    if name.blank? || !email.match?(URI::MailTo::EMAIL_REGEXP)
      return render(json: { error: "Add your name and a valid email so we can send your pass." }, status: :unprocessable_content)
    end
    @holdings.each { |holding| holding.update!(holder_name: name, holder_email: email) }
    boxes = FollowCheckout.boxes_for(@purchase.organization)
    @purchase.update!(follow_list_ids: FollowCheckout.chosen_ids(params, boxes)) if boxes.any?

    # Paid over time: the payments agreed to, and a season's box to keep the card for next season.
    if (error = agree_to_way_to_pay(@purchase, email: email, name: name))
      return render(json: { error: error }, status: :unprocessable_content)
    end

    if @purchase.total_cents.zero?
      TicketPurchaseSettlement.settle!(@purchase)
      return render(json: { redirect: holding_path })
    end

    render json: { client_secret: payment_intent.client_secret }
  rescue Stripe::StripeError => e
    Rails.logger.error("[TicketPassPurchases] purchase #{@purchase.id}: #{e.message}")
    render json: { error: "We couldn't reach our payment processor. Please try again." }, status: :bad_gateway
  end

  def done
    if @purchase.stripe_payment_intent_id.present? && !@purchase.paid?
      intent = Stripe::PaymentIntent.retrieve(@purchase.stripe_payment_intent_id)
      if intent.status == "succeeded"
        TicketPurchaseSettlement.settle!(@purchase, payment_intent_id: intent.id, charge_id: intent.latest_charge, amount_cents: (intent.amount if paying_over_time_chosen?))
      elsif intent.status == "requires_payment_method"
        return redirect_to(tickets_pass_purchase_path(token: @purchase.token, **embed_params), alert: "That payment didn't go through. Please try another way to pay.")
      end
    end
    redirect_to holding_path
  rescue Stripe::StripeError => e
    Rails.logger.error("[TicketPassPurchases] done for purchase #{@purchase.id}: #{e.message}")
    redirect_to holding_path
  end

  private

  def set_purchase
    @purchase = TicketPurchase.find_by!(token: params[:token].to_s)
    @holdings = @purchase.ticket_pass_holdings.includes(ticket_pass: { coverages: :production }).to_a
    raise ActiveRecord::RecordNotFound if @holdings.empty?

    @pass = @holdings.first.ticket_pass
    @organization = @purchase.organization
    use_time_zone_of(@organization)
    @ticketing_profile = TicketingProfile.for(@organization)
  end

  # Where a paid purchase lands: the pass's page, or (a season's "They
  # choose" subscription) the subscriber's page, where they pick their dates.
  def holding_path
    subscription = @pass.subscription? ? @purchase.ticket_subscriptions.first : nil
    return tickets_subscription_path(token: subscription.token, **embed_params) if subscription

    tickets_pass_holding_path(token: @holdings.first.token, **embed_params)
  end

  def human_pace?
    return false if params[:website].present?

    @purchase.created_at <= TicketCheckoutsController::MIN_SECONDS_TO_PAY.seconds.ago
  end

  def paying_over_time_chosen?
    Ticketing::SeatPayments.plans_for(@purchase).exists?
  end

  def payment_intent
    # Paid over time, the card pays the first payment today and is saved for the rest.
    due_now = due_now_cents(@purchase.total_cents)
    holder = @holdings.first
    keep_card = keep_card_params(@purchase, email: holder.holder_email, name: holder.holder_name)
    if @purchase.stripe_payment_intent_id.present?
      intent = Stripe::PaymentIntent.retrieve(@purchase.stripe_payment_intent_id)
      return intent if intent.amount == due_now && intent.status != "canceled" && intent.try(:setup_future_usage).present? == keep_card.any?
    end

    intent = Stripe::PaymentIntent.create(
      { amount: due_now, **keep_card, currency: "usd", automatic_payment_methods: { enabled: true },
        description: "#{@pass.name} · #{@organization.name}".first(250),
        metadata: { type: "ticket_purchase", ticket_purchase_id: @purchase.id, organization_id: @organization.id, ticket_pass_id: @pass.id },
        transfer_group: "org_#{@organization.id}", **StatementDescriptor.params_for(@organization) },
      { idempotency_key: "ticket-purchase-#{@purchase.id}-#{due_now}#{'-kept' if keep_card.any?}" }
    )
    @purchase.update!(stripe_payment_intent_id: intent.id)
    intent
  end

  # The checkout partial tells a superadmin (never a buyer) when Stripe's
  # publishable key is missing; the same helper every checkout page has.
  def superadmin_viewer?
    authenticated? && Current.user&.superadmin?
  end
end
