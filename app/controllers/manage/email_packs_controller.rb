# frozen_string_literal: true

module Manage
  # Email credits for Newsletters: the Email credits page (index), and
  # purchasing them from the Purchase email credits window
  # (manage/email_packs/_window; EmailPackPurchase). On Pro a purchase goes
  # on the next monthly bill. On the Producer plan it is paid by card: the
  # first time the window takes the card (intent, then done when the payment
  # is in), and after that the kept card is charged in one press (create).
  # For owners and managers, and whoever's role gives them Newsletters to
  # manage (Tim, 2026-12-08: a marketing person can "send newsletters and do
  # everything related to that"), like the rest of the section.
  class EmailPacksController < ManageController
    before_action :ensure_org_owner_or_manager

    PER_PAGE = 50

    # The Email credits page: what the organization has, everything that
    # added or used email credits (EmailCreditsHistory), and buying more.
    def index
      @allowance = FollowerEmailAllowance.new(Current.organization)
      @history = EmailCreditsHistory.new(Current.organization)
      @show = params[:show].presence_in(EmailCreditsHistory::SHOWS)
      lines = @history.lines(@show)
      @total = lines.size
      @pages = [ (@total / PER_PAGE.to_f).ceil, 1 ].max
      @page = params[:page].to_i.clamp(1, @pages)
      @lines = lines.slice((@page - 1) * PER_PAGE, PER_PAGE) || []
      @card = @allowance.by_card? ? EmailPackPurchase.card(Current.organization) : nil
    end

    def create
      organization = Current.organization
      packs = params[:packs].to_i
      credits = helpers.email_credits_count(packs * FollowerEmailBlock::EMAILS)
      if FollowerEmailBlock.by_card?(organization)
        EmailPackPurchase.charge!(organization, packs: packs, by: Current.user, token: params[:purchase_token], follower_email: draft)
        card = EmailPackPurchase.card(organization.reload)
        redirect_to back_path, notice: "#{credits} added, paid with the #{card[:brand]} ending #{card[:last4]}. A receipt is on its way to #{Current.user.email_address}."
      else
        block = EmailPackPurchase.add_to_bill!(organization, packs: packs, by: Current.user, follower_email: draft)
        redirect_to back_path, notice: "#{credits} added. #{helpers.number_to_currency(block.price_cents / 100.0, precision: 0)} goes on your next monthly bill."
      end
    rescue EmailPackPurchase::Error => e
      redirect_to back_path, alert: e.message
    end

    # The first time, or with another card: a payment for the window to
    # finish with the card typed there.
    def intent
      payment = EmailPackPurchase.start!(Current.organization, packs: params[:packs].to_i, by: Current.user, follower_email: draft)
      render json: { client_secret: payment.client_secret, id: payment.id }
    rescue EmailPackPurchase::Error => e
      render json: { error: e.message }, status: :unprocessable_entity
    end

    # Back from the card: the pack is added if the payment is in.
    def done
      payment = Stripe::PaymentIntent.retrieve(params[:payment_intent].to_s)
      return redirect_to(back_path, alert: "That payment isn't #{Current.organization.name}'s.") unless payment.metadata["organization_id"].to_i == Current.organization.id

      block = EmailPackPurchase.settle!(payment)
      if block
        redirect_to back_path, notice: "#{helpers.email_credits_count(block.emails)} added. A receipt is on its way to #{Current.user.email_address}, and the card is kept for next time."
      else
        redirect_to back_path, alert: "The payment didn't go through. Nothing was charged, and no email credits were added."
      end
    rescue Stripe::StripeError => e
      Rails.logger.error("[EmailPacks] done for org #{Current.organization.id}: #{e.message}")
      redirect_to back_path, alert: "We couldn't confirm the payment. If your card was charged, the email credits will be added within a few minutes."
    end

    def remove_card
      EmailPackPurchase.remove_card!(Current.organization)
      redirect_to back_path, notice: "The card is removed. The next time you purchase email credits, you enter a card again."
    end

    private

    # A draft the purchase is for: the send window it returns to.
    def draft
      return @draft if defined?(@draft)

      @draft = Current.organization.follower_emails.drafts.find_by(id: params[:email_id])
    end

    def back_path
      return manage_edit_follower_email_path(draft, review: 1) if draft

      case params[:return_to]
      when "credits" then manage_email_credits_path
      when "settings" then manage_mailing_list_settings_path(section: "emails")
      when "billing" then section_manage_organization_path(Current.organization, section: "billing")
      else manage_mailing_lists_path
      end
    end
  end
end
