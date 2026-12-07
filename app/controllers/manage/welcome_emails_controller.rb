# frozen_string_literal: true

module Manage
  # Newsletters → Welcome email (FollowerWelcome; newsletters plan, step 8):
  # the one email an organization writes once, in the same composer as a
  # newsletter, that goes by itself to each new follower, and the switch
  # that turns it on. It has no audience and is never "sent" from here: it
  # saves as it is typed, and a test can go to the manager.
  class WelcomeEmailsController < ManageController
    before_action :set_email

    def show
      organization = Current.organization
      @state = FollowerWelcome.state(organization, @email)
      @allowance = FollowerEmailAllowance.new(organization)
      copies = @email.follower_email_deliveries
      @sent_count = copies.where.not(sent_at: nil).count
      @opened_count = copies.opened.count
      load_choices
    end

    # The composer saves as it is typed (a JSON answer), and Save posts the
    # same form.
    def update
      @email.assign_attributes(params.fetch(:follower_email, {}).permit(:subject, :preheader))
      @email.blocks = EmailBlocks.clean(@email, params[:blocks] || {}, params[:block_order]) if params.key?(:block_order) || params.key?(:blocks)
      @email.save!
      respond_to do |format|
        format.json { render json: { saved: true } }
        format.html { redirect_to manage_welcome_email_path, notice: "Welcome email saved." }
      end
    end

    # "Send it to each new follower", on or off.
    def switch
      on = params[:on] == "1"
      Current.organization.update!(welcome_email_on: on)
      redirect_to manage_welcome_email_path, status: :see_other,
                  notice: on ? "The welcome email is on." : "The welcome email is off. No new follower is sent it."
    end

    # A picture for an image block, kept on the email.
    def image
      file = params[:image]
      return render(json: { error: "Choose a picture." }, status: :unprocessable_entity) unless file.respond_to?(:content_type)
      return render(json: { error: "Use a PNG, JPEG, GIF, or WebP picture." }, status: :unprocessable_entity) unless FollowerEmailsController::IMAGE_TYPES.include?(file.content_type)
      return render(json: { error: "Use a picture under 8 MB." }, status: :unprocessable_entity) if file.size > FollowerEmailsController::IMAGE_MAX

      @email.images.attach(file)
      attachment = @email.images.attachments.order(:id).last
      render json: { id: attachment.blob_id, url: url_for(attachment.variant(resize_to_limit: [ 600, 600 ])) }
    end

    # The email exactly as a new follower gets it, for the page's preview frame.
    def preview
      follower = params[:follower_id].present? ? Current.organization.followers.find_by(id: params[:follower_id]) : nil
      message = FollowerMailer.preview(@email, Current.user.person&.name.to_s.split.first, follower: follower, dark: params[:dark].present?).message
      html = message.html_part ? message.html_part.body.decoded : message.body.decoded
      render html: html.html_safe, layout: false
    end

    # A test to up to five addresses: the email as it is now, with a line
    # saying it's a test. It uses none of the organization's emails.
    def test
      limit = FollowerEmailsController::TEST_ADDRESSES
      addresses = params[:addresses].to_s.split(/[\s,;]+/).map(&:strip).compact_blank.uniq
      addresses = [ Current.user.email_address ] if addresses.empty?
      bad = addresses.reject { |address| address.match?(URI::MailTo::EMAIL_REGEXP) }
      back = manage_welcome_email_path
      return redirect_to(back, alert: "#{bad.to_sentence} #{bad.one? ? "isn't an email address" : "aren't email addresses"}.") if bad.any?
      return redirect_to(back, alert: "A test goes to #{limit} addresses at most.") if addresses.size > limit

      addresses.each { |address| FollowerMailer.test_email(@email, Current.user, to: address, note: params[:note]).deliver_later }
      redirect_to back, notice: "A test is on its way to #{addresses.to_sentence}."
    end

    private

    def set_email
      @email = FollowerWelcome.email_for(Current.organization, created_by: Current.user)
    end

    # What the composer's pickers offer, as a newsletter's do.
    def load_choices
      organization = Current.organization
      @lists = organization.mailing_lists.active.main_first.to_a
      upcoming = Show.joins(:production).includes(:production, :ticket_listing)
                     .where(productions: { organization_id: organization.id }, canceled: false)
                     .where(date_and_time: Time.current..).order(:date_and_time).limit(80).to_a
      chosen = @email.shows
      @show_choices = chosen + upcoming.reject { |show| chosen.map(&:id).include?(show.id) }
      @courses = CourseOffering.joins(:production).includes(:production).where(productions: { organization_id: organization.id }).active.order(created_at: :desc).limit(40).to_a
      @images = @email.images.attachments.includes(:blob).index_by(&:blob_id)
      @preview_followers = organization.followers.subscribed.includes(:follower_sources).where.not(name: [ nil, "" ]).order(created_at: :desc).limit(25).to_a
      # The ways someone joins by themselves that this organization has.
      @ways = [ "your sign-up page or the form on your website" ]
      if organization.ticketing_profile&.enabled?
        @ways.unshift("the box at checkout", "the Follow box on your ticket page")
      end
      @ways << "a course's sign-up page" if @courses.any?
    end
  end
end
