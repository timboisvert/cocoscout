# frozen_string_literal: true

module Manage
  # Newsletters settings (a leaf): how emails look and where replies go,
  # what checkout offers, and the emails the organization can still send.
  class MailingListSettingsController < ManageController
    SECTIONS = %w[look checkout contractors emails].freeze
    SECTION_LABELS = { "look" => "Email look and replies", "checkout" => "Checkout", "contractors" => "Contractors' mailing lists",
                       "emails" => "Email credits" }.freeze
    LOOK_IMAGE_TYPES = %w[image/png image/jpeg image/webp].freeze
    LOOK_IMAGE_MAX = 8.megabytes

    def show
      # The section was "Allowance" before Newsletters opened on every plan.
      return redirect_to(manage_mailing_list_settings_path(section: "emails")) if params[:section] == "allowance"

      @section = params[:section].presence_in(SECTIONS) || "look"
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

    def update_look
      attrs = params.require(:organization).permit(:email_accent_color, :email_footer_line, :email_website_url, :email_instagram, :email_mailing_address, :newsletter_reply_to,
                                                   :email_header_style, :email_font, :email_button_shape)
      attrs[:email_accent_color] = nil unless Organization::EMAIL_ACCENTS.value?(attrs[:email_accent_color])
      attrs[:email_header_style] = attrs[:email_header_style].to_s.presence_in(Organization::EMAIL_HEADER_STYLES) if attrs.key?(:email_header_style)
      attrs[:email_font] = attrs[:email_font].to_s.presence_in(Organization::EMAIL_FONTS.keys) if attrs.key?(:email_font)
      attrs[:email_button_shape] = attrs[:email_button_shape].to_s.presence_in(Organization::EMAIL_BUTTON_SHAPES.keys) if attrs.key?(:email_button_shape)
      banner = params.dig(:organization, :email_banner)
      if banner.present? && !(banner.respond_to?(:content_type) && LOOK_IMAGE_TYPES.include?(banner.content_type) && banner.size <= LOOK_IMAGE_MAX)
        return redirect_to(manage_mailing_list_settings_path(section: "look"), alert: "Use a PNG, JPEG, or WebP banner under 8 MB.")
      end
      attrs[:newsletter_reply_to] = attrs[:newsletter_reply_to].to_s.strip.presence if attrs.key?(:newsletter_reply_to)
      if attrs[:newsletter_reply_to].present? && !attrs[:newsletter_reply_to].match?(URI::MailTo::EMAIL_REGEXP)
        return redirect_to(manage_mailing_list_settings_path(section: "look"), alert: "Enter a working email address for replies.")
      end

      Current.organization.update!(attrs)
      Current.organization.logo.attach(params[:organization][:logo]) if params.dig(:organization, :logo).present?
      Current.organization.email_banner.attach(banner) if banner.present?
      redirect_to manage_mailing_list_settings_path(section: "look"), notice: "Saved."
    end

    # A sample email in the organization's look, for the settings page: its
    # top, lettering, color, button, and foot, with words that are only a
    # sample.
    def look_preview
      organization = Current.organization
      sample = organization.follower_emails.new(subject: "A sample", status: "draft", blocks: [
        { "id" => "a", "type" => "heading", "text" => "This is a heading" },
        { "id" => "b", "type" => "text", "html" => "<div>Hi {{first_name}},</div><div><br></div><div>This is how your words look in an email, with <a href=\"#\">a link</a> in your color. Your own emails say whatever you write.</div>" },
        { "id" => "c", "type" => "button", "label" => "Get tickets", "url" => "https://www.cocoscout.com" },
        { "id" => "d", "type" => "quote", "text" => "The funniest night I've had all year.", "by" => "Someone in the third row" }
      ])
      message = FollowerMailer.preview(sample, Current.user.person&.name.to_s.split.first).message
      render html: (message.html_part ? message.html_part.body.decoded : message.body.decoded).html_safe, layout: false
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
