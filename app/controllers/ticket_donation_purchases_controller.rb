# frozen_string_literal: true

# Paying for a donation by itself (Tim, 2026-12-08): no show, so the
# checkout is the purchase itself, at /tickets/donation-checkout/<token>,
# with the same Payment Element as tickets. It starts from the
# organization's donation page (TicketGivingController) or from the door
# with no ticket ("Scan to pay"); given, the donor lands on its thank-you
# page (TicketDonationsController).
class TicketDonationPurchasesController < ApplicationController
  include TicketingEmbeddable

  allow_unauthenticated_access
  skip_forgery_protection only: %i[pay donation]

  before_action :set_purchase
  helper_method :superadmin_viewer?

  def show
    return redirect_to(thanks_path) if @purchase.paid?

    @expired = @purchase.status != "pending" || @purchase.hold_expired?
  end

  # The box's choices: another amount, or the answer to "cover the fees?".
  def donation
    covered = params.key?(:covered) ? ActiveModel::Type::Boolean.new.cast(params[:covered]) : nil
    Ticketing::Donations.change_page!(@purchase, amount_cents: (params[:amount].to_s.delete("$, ").to_f * 100).round, covered: covered)
    @purchase.reload
    box = DonationCheckout.for_purchase(@purchase)
    render json: { total_cents: @purchase.total_cents, card_cents: @purchase.card_cents,
                   summary_html: render_to_string(partial: "ticket_donation_purchases/summary", formats: [ :html ], locals: { purchase: @purchase }),
                   donation_html: render_to_string(partial: "ticket_checkouts/donation", formats: [ :html ], locals: { box: box, change_link: start_over_path }),
                   consent_html: (render_to_string(partial: "ticket_donation_purchases/monthly", formats: [ :html ], locals: { purchase: @purchase }) if @monthly),
                   donation_waiting: box.waiting_words.to_s }
  rescue Ticketing::Donations::Error => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  def pay
    return render(json: { redirect: thanks_path }) if @purchase.paid?
    return render(json: { error: "This checkout ran out. Please start again." }, status: :unprocessable_content) if @purchase.status != "pending" || @purchase.hold_expired?
    return render(json: { error: "Please check your details and try again." }, status: :unprocessable_content) unless human_pace?
    if (waiting = DonationCheckout.for_purchase(@purchase).waiting_words)
      return render(json: { error: waiting.sub(" above.", " first.") }, status: :unprocessable_content)
    end

    # At the door a name and an email are optional; online they are where
    # the receipt goes.
    name = params[:buyer_name].to_s.squish
    email = params[:buyer_email].to_s.strip.downcase
    valid_email = email.match?(URI::MailTo::EMAIL_REGEXP)
    if @at_door ? (email.present? && !valid_email) : (name.blank? || !valid_email)
      message = @at_door ? "Check your email address, or leave it blank." : "Add your name and a valid email so we can send your receipt."
      return render(json: { error: message }, status: :unprocessable_content)
    end
    # Skip the thank-you: nothing is issued, and the receipt says nothing
    # was received in return (DonationThanks).
    @donation.update!(donor_name: name.presence, donor_email: email.presence, thank_you_declined: params[:skip_thank_you] == "1")
    # Give monthly: the box has to be checked, and what it said is kept.
    if @monthly && (problem = Ticketing::MonthlyGiving.agree!(@monthly, @donation, agreed: params[:give_monthly] == "1", request: request))
      return render(json: { error: problem }, status: :unprocessable_content)
    end

    render json: { client_secret: payment_intent.client_secret }
  rescue Stripe::StripeError => e
    Rails.logger.error("[TicketDonationPurchases] purchase #{@purchase.id}: #{e.message}")
    render json: { error: "We couldn't reach our payment processor. Please try again." }, status: :bad_gateway
  end

  def done
    if @purchase.stripe_payment_intent_id.present? && !@purchase.paid?
      intent = Stripe::PaymentIntent.retrieve(@purchase.stripe_payment_intent_id)
      if intent.status == "succeeded"
        TicketPurchaseSettlement.settle!(@purchase, payment_intent_id: intent.id, charge_id: intent.latest_charge, amount_cents: intent.amount)
      elsif intent.status == "requires_payment_method"
        return redirect_to(tickets_donation_purchase_path(token: @purchase.token, **embed_params), alert: "That payment didn't go through. Please try another way to pay.")
      end
    end
    redirect_to thanks_path
  rescue Stripe::StripeError => e
    Rails.logger.error("[TicketDonationPurchases] done for purchase #{@purchase.id}: #{e.message}")
    redirect_to thanks_path
  end

  private

  def set_purchase
    @purchase = TicketPurchase.find_by!(token: params[:token].to_s)
    # A donation by itself: a checkout with tickets pays at its own address.
    raise ActiveRecord::RecordNotFound if @purchase.ticket_orders.exists?

    @donation = @purchase.ticket_donations.where.not(status: "canceled").first || @purchase.ticket_donations.first
    raise ActiveRecord::RecordNotFound unless @donation

    @organization = @purchase.organization
    @ticketing_profile = TicketingProfile.for(@organization)
    @at_door = @donation.channel.start_with?("door_")
    # "Give monthly" was chosen on the page (Ticketing::MonthlyGiving).
    @monthly = Ticketing::MonthlyGiving.plan_for(@donation)
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile, @donation.ticket_listing&.production_ticketing, @donation.ticket_listing))
    use_time_zone_of(@organization)
  end

  def thanks_path
    tickets_donation_path(token: @donation.token, **embed_params)
  end

  # Where "Change the amount" goes: the donation page, to start again.
  # Given on a campaign's own page, that page.
  def start_over_path
    campaign = @donation.donation_campaign if @donation.channel == "page"
    return donation_campaign_page_path(code: campaign.short_code!, **embed_params) if campaign

    tickets_give_path(org: @ticketing_profile.slug, **embed_params) if DonationSettings.for_organization(@organization).page?
  end
  helper_method :start_over_path

  def human_pace?
    return false if params[:website].present?

    @purchase.created_at <= TicketCheckoutsController::MIN_SECONDS_TO_PAY.seconds.ago
  end

  def payment_intent
    if @purchase.stripe_payment_intent_id.present?
      intent = Stripe::PaymentIntent.retrieve(@purchase.stripe_payment_intent_id)
      return intent if intent.amount == @purchase.total_cents && intent.status != "canceled" && intent.try(:setup_future_usage).present? == @monthly.present?
    end

    # A monthly donation saves the card it's paid with, on the donor's own
    # customer record (Ticketing::SavedCards).
    saved = @monthly ? Ticketing::MonthlyGiving.saved_card_params(@monthly) : {}
    intent = Stripe::PaymentIntent.create(
      { amount: @purchase.total_cents, currency: "usd", automatic_payment_methods: { enabled: true },
        description: "#{@monthly ? 'Monthly donation' : 'Donation'} · #{@organization.name}".first(250),
        metadata: { type: "ticket_purchase", ticket_purchase_id: @purchase.id, organization_id: @organization.id, ticket_donation_id: @donation.id },
        transfer_group: "org_#{@organization.id}", **StatementDescriptor.params_for(@organization), **saved },
      { idempotency_key: "ticket-purchase-#{@purchase.id}-#{@purchase.total_cents}#{'-saved' if saved.any?}" }
    )
    @purchase.update!(stripe_payment_intent_id: intent.id)
    intent
  end

  def superadmin_viewer?
    authenticated? && Current.user&.superadmin?
  end
end
