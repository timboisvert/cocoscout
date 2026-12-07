# frozen_string_literal: true

module Manage
  # Buying emails for Newsletters, from the Buy emails window
  # (manage/email_packs/_window; EmailPackPurchase). On Pro a pack goes on
  # the next monthly bill. On the Producer plan it is paid by card: the
  # first time the window takes the card (intent, then done when the payment
  # is in), and after that the kept card is charged in one press (create).
  # For owners and managers, like the rest of the section.
  class EmailPacksController < ManageController
    before_action :ensure_org_owner_or_manager

    def create
      organization = Current.organization
      packs = params[:packs].to_i
      emails = helpers.number_with_delimiter(packs * FollowerEmailBlock::EMAILS)
      if FollowerEmailBlock.by_card?(organization)
        EmailPackPurchase.charge!(organization, packs: packs, by: Current.user, token: params[:purchase_token], follower_email: draft)
        card = EmailPackPurchase.card(organization.reload)
        redirect_to back_path, notice: "#{emails} emails added, paid with the #{card[:brand]} ending #{card[:last4]}. A receipt is on its way to #{Current.user.email_address}."
      else
        block = EmailPackPurchase.add_to_bill!(organization, packs: packs, by: Current.user, follower_email: draft)
        redirect_to back_path, notice: "#{emails} emails added. #{helpers.number_to_currency(block.price_cents / 100.0, precision: 0)} goes on your next bill."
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
        redirect_to back_path, notice: "#{helpers.number_with_delimiter(block.emails)} emails added. A receipt is on its way to #{Current.user.email_address}, and the card is kept for next time."
      else
        redirect_to back_path, alert: "The payment didn't go through. Nothing was charged, and no emails were added."
      end
    rescue Stripe::StripeError => e
      Rails.logger.error("[EmailPacks] done for org #{Current.organization.id}: #{e.message}")
      redirect_to back_path, alert: "We couldn't confirm the payment. If your card was charged, the emails will be added within a few minutes."
    end

    def remove_card
      EmailPackPurchase.remove_card!(Current.organization)
      redirect_to back_path, notice: "The card is removed. The next time you buy emails, you will be asked for one."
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
      when "settings" then manage_mailing_list_settings_path(section: "emails")
      when "billing" then section_manage_organization_path(Current.organization, section: "billing")
      else manage_mailing_lists_path
      end
    end
  end
end
