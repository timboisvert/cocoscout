# frozen_string_literal: true

module Manage
  # Newsletters settings (a leaf): how emails look and where replies go,
  # what checkout offers, and the emails the organization can still send.
  class MailingListSettingsController < ManageController
    SECTIONS = %w[look checkout emails].freeze
    SECTION_LABELS = { "look" => "Email look and replies", "checkout" => "Checkout", "emails" => "Emails" }.freeze

    def show
      # The section was "Allowance" before Newsletters opened on every plan.
      return redirect_to(manage_mailing_list_settings_path(section: "emails")) if params[:section] == "allowance"

      @section = params[:section].presence_in(SECTIONS) || "look"
      @organization = Current.organization
      @profile = TicketingProfile.for(@organization)
      @allowance = FollowerEmailAllowance.new(@organization)
      @collecting_lists = @organization.mailing_lists.active.where(kind: "group").includes(:productions).order(:name).to_a
    end

    def update_look
      attrs = params.require(:organization).permit(:email_accent_color, :email_footer_line, :email_website_url, :email_instagram, :email_mailing_address, :newsletter_reply_to)
      attrs[:email_accent_color] = nil unless Organization::EMAIL_ACCENTS.value?(attrs[:email_accent_color])
      attrs[:newsletter_reply_to] = attrs[:newsletter_reply_to].to_s.strip.presence if attrs.key?(:newsletter_reply_to)
      if attrs[:newsletter_reply_to].present? && !attrs[:newsletter_reply_to].match?(URI::MailTo::EMAIL_REGEXP)
        return redirect_to(manage_mailing_list_settings_path(section: "look"), alert: "Enter a working email address for replies.")
      end

      Current.organization.update!(attrs)
      Current.organization.logo.attach(params[:organization][:logo]) if params.dig(:organization, :logo).present?
      redirect_to manage_mailing_list_settings_path(section: "look"), notice: "Saved."
    end

    # The "Before your first email" window: where replies go and the mailing
    # address, requested once by the send window, then back to it.
    def update_replies
      organization = Current.organization
      reply_to = params[:newsletter_reply_to].to_s.strip
      address = params[:email_mailing_address].to_s.strip
      draft = organization.follower_emails.drafts.find_by(id: params[:email_id])
      back = draft ? manage_edit_follower_email_path(draft, review: 1) : manage_mailing_list_settings_path(section: "look")
      return redirect_to(back, alert: "Enter a working email address for replies.") unless reply_to.match?(URI::MailTo::EMAIL_REGEXP)
      return redirect_to(back, alert: "Enter a mailing address. The law requires one in every marketing email.") if address.blank?

      organization.update!(newsletter_reply_to: reply_to, email_mailing_address: address)
      redirect_to back
    end

    def update_checkout
      profile = TicketingProfile.for(Current.organization)
      profile.update!(params.require(:ticketing_profile).permit(:follow_at_checkout, :follow_boxes_ticked, :follow_main_words))
      # Boxes switched on: a contractor's box that was waiting is on now, and
      # the contractor's side is notified (ContractMailingLists).
      ContractMailingLists.announce_waiting!(Current.organization) if profile.follow_at_checkout
      redirect_to manage_mailing_list_settings_path(section: "checkout"), notice: "Saved."
    end
  end
end
