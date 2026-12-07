# frozen_string_literal: true

module Manage
  # Newsletters settings (a leaf): where replies go and the mailing address,
  # what checkout offers, and the emails the organization can still send.
  # How emails look is Your look, under Templates
  # (NewsletterTemplatesController#look).
  class MailingListSettingsController < ManageController
    SECTIONS = %w[replies checkout contractors emails].freeze
    SECTION_LABELS = { "replies" => "Replies and mailing address", "checkout" => "Checkout", "contractors" => "Contractors' mailing lists",
                       "emails" => "Email credits" }.freeze

    def show
      # The section was "Allowance" before Newsletters opened on every plan.
      return redirect_to(manage_mailing_list_settings_path(section: "emails")) if params[:section] == "allowance"
      # The section was "Email look and replies" until the look moved to
      # Templates.
      return redirect_to(manage_mailing_list_settings_path(section: "replies")) if params[:section] == "look"

      @section = params[:section].presence_in(SECTIONS) || "replies"
      @organization = Current.organization
      @profile = TicketingProfile.for(@organization)
      @allowance = FollowerEmailAllowance.new(@organization)
      @collecting_lists = @organization.mailing_lists.active.where(kind: "group").includes(:productions).order(:name).to_a
      load_contractor_boxes if @section == "contractors"
    end

    # This organization's own switch for one contractor, on every checkout
    # it sells that contractor's tickets from. Off removes nobody: the
    # people who already ticked the box still follow the contractor.
    def update_contractor_box
      list = ContractorBoxes.lists(Current.organization).find(params[:id])
      on = params[:offered] == "1"
      ContractMailingLists.set_offered_everywhere!(list, on)
      name = list.contractor_display_name
      back = manage_mailing_list_settings_path(section: "contractors", q: params[:q].presence, show: params[:show].presence)
      redirect_to back, status: :see_other,
                  notice: on ? "Your checkout offers #{helpers.possessive(name)} mailing list again." :
                               "Your checkout no longer offers #{helpers.possessive(name)} mailing list. The people who already joined still follow #{name}."
    end

    # Where replies go and the mailing address, from the settings page.
    # Each is saved by itself. (The address still carries "look": the look
    # was saved here until it moved to Templates, Your look.)
    def update_look
      attrs = params.require(:organization).permit(:email_mailing_address, :newsletter_reply_to)
      attrs[:newsletter_reply_to] = attrs[:newsletter_reply_to].to_s.strip.presence if attrs.key?(:newsletter_reply_to)
      if attrs[:newsletter_reply_to].present? && !attrs[:newsletter_reply_to].match?(URI::MailTo::EMAIL_REGEXP)
        return redirect_to(manage_mailing_list_settings_path(section: "replies"), alert: "Enter a working email address for replies.")
      end

      Current.organization.update!(attrs)
      redirect_to manage_mailing_list_settings_path(section: "replies"), notice: "Saved."
    end

    # The sample email is on Your look now.
    def look_preview
      redirect_to manage_newsletter_look_preview_path
    end

    # The "Before your first email" window: where replies go and the mailing
    # address, requested once by the send window, then back to it.
    def update_replies
      organization = Current.organization
      reply_to = params[:newsletter_reply_to].to_s.strip
      address = params[:email_mailing_address].to_s.strip
      draft = organization.follower_emails.drafts.find_by(id: params[:email_id])
      back = draft ? manage_edit_follower_email_path(draft, review: 1) : manage_mailing_list_settings_path(section: "replies")
      return redirect_to(back, alert: "Enter a working email address for replies.") unless reply_to.match?(URI::MailTo::EMAIL_REGEXP)
      return redirect_to(back, alert: "Enter a mailing address. The law requires one in every marketing email.") if address.blank?

      organization.update!(newsletter_reply_to: reply_to, email_mailing_address: address)
      redirect_to back
    end

    # The page of boxes: every contractor whose mailing list this
    # organization's checkout offers, found by name and narrowed to the
    # ones on or off.
    def load_contractor_boxes
      @q = params[:q].to_s.strip
      @show = params[:show].presence_in(%w[on off])
      rows = ContractorBoxes.rows(@organization)
      @box_counts = { all: rows.size, on: rows.count(&:on?), off: rows.count { |row| !row.on? } }
      rows = rows.select { |row| row.name.to_s.downcase.include?(@q.downcase) } if @q.present?
      rows = rows.select { |row| @show == "on" ? row.on? : !row.on? } if @show
      @boxes = rows
    end
    private :load_contractor_boxes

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
