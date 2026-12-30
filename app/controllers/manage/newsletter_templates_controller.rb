# frozen_string_literal: true

module Manage
  # Newsletters, Templates (the redesign's pages 22 to 24): the look every
  # email wears, and the layouts an email is started from. An organization's
  # own templates are NewsletterTemplate rows; the starters that come with
  # CocoScout are NewsletterStarters, named by key. "Use" makes a draft
  # (NewsletterTemplateFill) and opens it in the composer.
  class NewsletterTemplatesController < ManageController
    LOOK_IMAGE_TYPES = %w[image/png image/jpeg image/webp].freeze
    LOOK_IMAGE_MAX = 8.megabytes
    LOOK_FIELDS = %i[email_header_style email_header_align email_accent_color email_page_color email_font email_heading_font
                     email_button_shape email_footer_line email_footer_links email_footer_tickets email_website_url email_instagram].freeze
    EMAILS_OFFERED = 30

    before_action :set_template, only: %i[show edit canvas image update destroy preview use copy]
    # Writing is the whole window (Tim, 2026-12-30).
    layout :full_screen_editor_layout, only: :edit

    # The look on top, then the templates as cards: the organization's own,
    # then the starters it hasn't made its own.
    def index
      @organization = Current.organization
      NewsletterTemplate.made_for!(@organization)
      @own = @organization.newsletter_templates.listed.with_attached_images.to_a
      held = @own.filter_map(&:starter_key)
      @starters = NewsletterStarters.all(@organization).reject { |starter| held.include?(starter.key) }
      @show = params[:show].presence_in(%w[yours starters])
      @templates = { "yours" => @own, "starters" => @starters }.fetch(@show, @own + @starters)
      # The dates a template about one date can be about, for "Use".
      @dates = { "upcoming" => NewsletterTemplateFill.show_choices(@organization, "upcoming"),
                 "recent" => NewsletterTemplateFill.show_choices(@organization, "recent") }
      # "New template" can begin from an email already written.
      @emails = @organization.follower_emails.newsletters.where.not(subject: [ nil, "" ]).order(updated_at: :desc).limit(EMAILS_OFFERED).to_a
    end

    # "New template": empty, from a starter, or from one of the
    # organization's emails.
    def create
      organization = Current.organization
      name = params[:name].to_s.squish.first(NewsletterTemplate::NAME_MAX)
      kind, value = params[:from].to_s.split(":", 2)
      template = case kind
      when "starter"
        starter = NewsletterStarters.find(organization, value) || raise(ActiveRecord::RecordNotFound)
        NewsletterTemplate.from_starter!(organization, starter, user: Current.user).tap { |made| made.update!(name: name) if name.present? }
      when "email"
        email = organization.follower_emails.newsletters.find(value)
        NewsletterTemplate.from_email!(email, name: name.presence || email.subject.presence || "A saved email", user: Current.user)
      else
        return redirect_to(manage_newsletter_templates_path, alert: "Enter a name for the template.") if name.blank?

        organization.newsletter_templates.create!(name: name, created_by: Current.user)
      end
      redirect_to manage_newsletter_template_path(template), notice: "#{template.name} is one of your templates now."
    end

    # "Save as a template", for any of the organization's emails, draft or
    # sent.
    def save_email
      email = Current.organization.follower_emails.newsletters.find(params[:id])
      name = params[:name].to_s.squish.presence || email.subject.to_s.squish.presence || "A saved email"
      template = NewsletterTemplate.from_email!(email, name: name, user: Current.user)
      redirect_to manage_newsletter_template_path(template), notice: "Saved as a template. The dates in it are chosen again each time it is used."
    end

    # A template's own page: its name, what fills itself, and the email it
    # would start today.
    def show
      @organization = Current.organization
      @dates = { "upcoming" => NewsletterTemplateFill.show_choices(@organization, "upcoming"),
                 "recent" => NewsletterTemplateFill.show_choices(@organization, "recent") }
      # The subject as an email started today would have it.
      @subject = NewsletterTemplateFill.new(@organization, @template, preview: true).subject
    end

    # The template in the builder an email is written in (the redesign's
    # page 24): its blocks to add, move, and change, with the parts only a
    # template has (NewsletterTemplateBuilder).
    def edit
      full_screen_editor!
      @organization = Current.organization
      # The builder's partials read an email: this one is never kept.
      @email = @organization.follower_emails.new(status: "draft", subject: @template.subject, preheader: @template.preheader)
      @blocks = NewsletterTemplateBuilder.blocks(@template)
      @lists = @organization.mailing_lists.active.main_first.to_a
      @courses = CourseOffering.joins(:production).includes(:production).where(productions: { organization_id: @organization.id }).active.order(created_at: :desc).limit(40).to_a
      @images = @template.images.attachments.includes(:blob).index_by(&:blob_id)
      @contractors = @organization.contractors.order(:name).limit(200).to_a
      @dates = { "upcoming" => NewsletterTemplateFill.show_choices(@organization, "upcoming"),
                 "recent" => NewsletterTemplateFill.show_choices(@organization, "recent") }
    end

    # The template as the builder draws it, for its frame.
    def canvas
      render html: NewsletterTemplateBuilder.canvas_html(@template).html_safe, layout: false
    end

    # A picture for one of the template's image blocks.
    def image
      file = params[:image]
      return render(json: { error: "Choose a picture." }, status: :unprocessable_entity) unless file.respond_to?(:content_type)
      return render(json: { error: "Use a PNG, JPEG, GIF, or WebP picture." }, status: :unprocessable_entity) unless FollowerEmailsController::IMAGE_TYPES.include?(file.content_type)
      return render(json: { error: "Use a picture under 8 MB." }, status: :unprocessable_entity) if file.size > FollowerEmailsController::IMAGE_MAX

      @template.images.attach(file)
      attachment = @template.images.attachments.order(:id).last
      render json: { id: attachment.blob_id, url: url_for(attachment.variant(resize_to_limit: [ 600, 600 ])) }
    end

    # Rename in place, or (from the builder, which saves as it is typed) the
    # subject, the preview line, and the blocks.
    def update
      return save_layout if params.key?(:block_order) || params.key?(:blocks)

      name = params.dig(:newsletter_template, :name).to_s.squish.first(NewsletterTemplate::NAME_MAX)
      return redirect_to(manage_newsletter_template_path(@template), alert: "Enter a name for the template.") if name.blank?

      @template.update!(name: name)
      redirect_to manage_newsletter_template_path(@template), notice: "Renamed."
    end

    def destroy
      name = @template.name
      @template.destroy!
      redirect_to manage_newsletter_templates_path, notice: "#{name} was deleted.", status: :see_other
    end

    # The email the template would start today, exactly as the mailer draws
    # it (for the page's preview frame). Nothing is kept.
    def preview
      html = NewsletterTemplateFill.preview_html(Current.organization, @template, first_name: reader_name, dark: params[:dark].present?)
      render html: html.html_safe, layout: false
    end

    # "Use": a draft made from the template, opened in the composer.
    def use = start_email(@template)
    def use_starter = start_email(starter)

    # "Make a copy" of one of the organization's own.
    def copy
      made = @template.copy!(user: Current.user)
      redirect_to manage_newsletter_template_path(made), notice: "This is a copy of #{@template.name}."
    end

    # "Make it yours": a starter, copied into the organization's own.
    def copy_starter
      made = NewsletterTemplate.from_starter!(Current.organization, starter, user: Current.user)
      redirect_to manage_newsletter_template_path(made), notice: "#{made.name} is one of your templates now."
    end

    # --- Your look ---

    def look
      @organization = Current.organization
      @check = EmailLookCheck.sentences(@organization)
      @ticket_page = NewsletterStarters.ticket_page_url(@organization)
      @ticket_colors = @ticket_page && PageColors.for(TicketingProfile.find_by(organization: @organization))
    end

    # The look saves by itself: every change posts here, and the answer
    # says what the color check finds and where the logo and banner now are.
    def update_look
      organization = Current.organization
      error = look_picture_error
      return answer_look(organization, error: error) if error

      organization.update!(look_attributes)
      logo, banner = params.dig(:organization, :logo), params.dig(:organization, :email_banner)
      organization.logo.attach(logo) if logo.present?
      organization.email_banner.attach(banner) if banner.present?
      answer_look(organization)
    end

    # A sample email in the organization's look, as the mailer draws it: one
    # of everything (a heading, words, a link, a button, a show, a quote, and
    # the foot), kept short so most of it shows at once. The words are only
    # a sample; the show is one of its own.
    def look_preview
      organization = Current.organization
      show = NewsletterTemplateFill.default_show(organization, "upcoming") || NewsletterTemplateFill.default_show(organization, "recent")
      blocks = [
        { "id" => "a", "type" => "heading", "text" => "A heading in your lettering" },
        { "id" => "b", "type" => "text", "html" => "<div>Hi {{first_name}},</div><div><br></div><div>This is how your words read. A link looks <a href=\"#\">like this</a>.</div>" },
        { "id" => "c", "type" => "button", "label" => "A button", "url" => "https://www.cocoscout.com" },
        (show ? { "id" => "d", "type" => "shows", "heading" => "", "mode" => "pick", "show_ids" => [ show.id ], "days" => 30 } : nil),
        { "id" => "e", "type" => "quote", "text" => "The funniest night I've had all year.", "by" => "Someone in the third row" }
      ].compact
      sample = organization.follower_emails.new(subject: "A sample", status: "draft", blocks: blocks)
      message = FollowerMailer.preview(sample, reader_name, dark: params[:dark].present?).message
      render html: (message.html_part ? message.html_part.body.decoded : message.body.decoded).html_safe, layout: false
    end

    private

    # The builder's save: it answers the way an email's does, with the
    # blocks as they were kept and the template drawn again.
    def save_layout
      words = params.fetch(:follower_email, {}).permit(:subject, :preheader)
      @template.subject = words[:subject].to_s.squish.first(200) if words.key?(:subject)
      @template.preheader = words[:preheader].to_s.squish.first(250).presence if words.key?(:preheader)
      @template.blocks = NewsletterTemplateBuilder.clean(@template, params[:blocks] || {}, params[:block_order])
      @template.save!
      render json: { saved: true, blocks: NewsletterTemplateBuilder.blocks(@template), canvas: NewsletterTemplateBuilder.canvas_html(@template) }
    end

    def set_template
      @template = Current.organization.newsletter_templates.find(params[:id])
    end

    # A starter is defined in code, the same for every organization: it is
    # not a record, and its words are written for this organization.
    def starter
      @starter ||= NewsletterStarters.find(Current.organization, params[:key]) || raise(ActiveRecord::RecordNotFound) # rubocop:disable CocoScout/UnscopedFind
    end

    # The first name the samples greet. An account whose name is only its
    # email address is greeted the way a follower without a name is.
    def reader_name
      name = Current.user.person&.name.to_s.split.first
      name.to_s.include?("@") ? nil : name
    end

    def start_email(template)
      organization = Current.organization
      fill = NewsletterTemplateFill.new(organization, template, show: NewsletterTemplateFill.find_show(organization, params[:show_id]))
      email = fill.draft!(user: Current.user, list: organization.mailing_lists.active.find_by(id: params[:list_id]),
                                 segment: organization.segments.find_by(id: params[:segment_id]))
      redirect_to manage_edit_follower_email_path(email)
    rescue NewsletterTemplateFill::NeedsShow
      redirect_to manage_newsletter_templates_path, alert: no_date_words(template)
    end

    def no_date_words(template)
      if template.wants == "recent"
        "#{template.name} is about a date that has happened, and none of your dates has happened in the last #{NewsletterTemplateFill::RECENT.in_days.to_i} days."
      else
        "#{template.name} is about one date, and you have no dates coming up. Add a date, and then start the email."
      end
    end

    # What the look form posted, each choice kept only when it is one of the
    # choices offered. A color that isn't one is left as it was.
    def look_attributes
      posted = params.fetch(:organization, {}).permit(*LOOK_FIELDS)
      attrs = {}
      attrs[:email_header_style] = posted[:email_header_style].to_s.presence_in(EmailLook::EMAIL_HEADER_STYLES) if posted.key?(:email_header_style)
      attrs[:email_header_align] = posted[:email_header_align].to_s.presence_in(EmailLook::EMAIL_HEADER_ALIGNS) if posted.key?(:email_header_align)
      accent = EmailLook.hex(posted[:email_accent_color])
      attrs[:email_accent_color] = accent if accent
      page = EmailLook.hex(posted[:email_page_color])
      # The standard page color is kept as nothing, so it follows the standard.
      attrs[:email_page_color] = (page == EmailLook::EMAIL_PAGE_DEFAULT ? nil : page) if page
      attrs[:email_font] = posted[:email_font].to_s.presence_in(EmailLook::EMAIL_FONTS.keys) if posted.key?(:email_font)
      attrs[:email_heading_font] = posted[:email_heading_font].to_s.presence_in(EmailLook::EMAIL_FONTS.keys) if posted.key?(:email_heading_font)
      attrs[:email_button_shape] = posted[:email_button_shape].to_s.presence_in(EmailLook::EMAIL_BUTTON_SHAPES.keys) if posted.key?(:email_button_shape)
      attrs[:email_footer_line] = posted[:email_footer_line].to_s.squish.first(400).presence if posted.key?(:email_footer_line)
      attrs[:email_footer_links] = posted[:email_footer_links] == "1" if posted.key?(:email_footer_links)
      attrs[:email_footer_tickets] = posted[:email_footer_tickets] == "1" if posted.key?(:email_footer_tickets)
      attrs[:email_website_url] = EmailBlocks.link(posted[:email_website_url]).presence if posted.key?(:email_website_url)
      attrs[:email_instagram] = posted[:email_instagram].to_s.strip.first(60).presence if posted.key?(:email_instagram)
      attrs
    end

    def look_picture_error
      [ params.dig(:organization, :logo), params.dig(:organization, :email_banner) ].compact_blank.each do |file|
        ok = file.respond_to?(:content_type) && LOOK_IMAGE_TYPES.include?(file.content_type) && file.size <= LOOK_IMAGE_MAX
        return "Use a PNG, JPEG, or WebP picture under 8 MB." unless ok
      end
      nil
    end

    def answer_look(organization, error: nil)
      respond_to do |format|
        format.json do
          if error
            render json: { saved: false, error: error }, status: :unprocessable_entity
          else
            render json: { saved: true, check: EmailLookCheck.sentences(organization), header: organization.email_header,
                           logo: look_picture(organization.logo, [ 160, 160 ]), banner: look_picture(organization.email_banner, [ 480, 240 ]) }
          end
        end
        format.html { redirect_to manage_newsletter_look_path, **(error ? { alert: error } : {}) }
      end
    end

    def look_picture(attachment, size)
      attachment.attached? && attachment.variable? ? url_for(attachment.variant(resize_to_limit: size)) : nil
    end
  end
end
