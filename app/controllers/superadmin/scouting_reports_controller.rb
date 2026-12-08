# frozen_string_literal: true

module Superadmin
  # The Scouting Report, "News for CocoScout Producers" (newsletters plan,
  # step 5): CocoScout's own newsletter to the people who run organizations.
  # Written here with the composer an organization writes its own in, sent
  # to an audience picked by plan and by what an organization has used
  # (ScoutingReportAudience), a test to the superadmins first
  # (ScoutingReportSender), and counted on the issue's own page
  # (ScoutingReportStats). Superadmins only, like every page here.
  class ScoutingReportsController < FinancesController
    IMAGE_TYPES = %w[image/png image/jpeg image/gif image/webp].freeze
    IMAGE_MAX = 8.megabytes
    # Times on these pages, and the time an issue is set to send.
    ZONE = "Central Time (US & Canada)"
    PREVIEW_ORGANIZATIONS = 200

    before_action :set_email, except: %i[index create address]

    def index
      issues = FollowerEmail.scouting_reports
      @drafts = issues.where(status: "draft").order(updated_at: :desc).to_a
      @scheduled = issues.where(status: "scheduled").order(:scheduled_at).to_a
      @sent = issues.where(status: %w[sending sent]).order(sent_at: :desc).limit(100).to_a
      opened = FollowerEmailDelivery.where(follower_email_id: @sent.map(&:id))
      @opened = opened.opened.group(:follower_email_id).count
      @clicked = opened.clicked.group(:follower_email_id).count
      @postal_address = ScoutingReport.postal_address
    end

    # A new issue starts with its masthead, one feature, and "Also new".
    def create
      email = FollowerEmail.create!(
        kind: "scouting_report", created_by: Current.user, subject: "", targets: ScoutingReportAudience.targets_from({}),
        blocks: [
          { "id" => EmailBlocks.new_id, "type" => "masthead", "issue" => Date.current.strftime("%B %Y") },
          { "id" => EmailBlocks.new_id, "type" => "feature", "image_id" => nil, "alt" => "", "heading" => "", "html" => "", "label" => "", "url" => "", "feature" => "", "plan" => "" },
          { "id" => EmailBlocks.new_id, "type" => "also_new", "heading" => "Also new", "items" => [] }
        ]
      )
      redirect_to edit_superadmin_scouting_report_path(email)
    end

    # CocoScout's own mailing address, at the foot of every copy.
    def address
      ScoutingReport.postal_address = params[:postal_address]
      if ScoutingReport.postal_address
        redirect_to superadmin_scouting_reports_path, notice: "Mailing address saved."
      else
        redirect_to superadmin_scouting_reports_path, alert: "Enter a mailing address. An issue can't be sent without one."
      end
    end

    def edit
      return redirect_to(superadmin_scouting_report_path(@email)) unless @email.draft?

      @audience = ScoutingReportAudience.new(@email)
      @images = @email.images.attachments.includes(:blob).index_by(&:blob_id)
      @organizations = Organization.includes(owner: :default_person).order(:name).limit(PREVIEW_ORGANIZATIONS).to_a
      @review = params[:review].present?
      @blocker = ScoutingReportSender.blocker(@email)
    end

    # The composer saves as it is typed (a JSON answer, with the audience's
    # new count), and its buttons post the same form.
    def update
      return answer_locked unless @email.draft?

      @email.assign_attributes(params.fetch(:follower_email, {}).permit(:subject, :preheader))
      if params.key?(:audience)
        kept = @email.targets.slice("tested_digest", "tested_at", "tested_to")
        @email.targets = ScoutingReportAudience.targets_from(params[:audience]).merge(kept)
      end
      @email.blocks = EmailBlocks.clean(@email, params[:blocks] || {}, params[:block_order]) if params.key?(:block_order) || params.key?(:blocks)
      @email.save!
      respond_to do |format|
        format.json do
          audience = ScoutingReportAudience.new(@email)
          render json: { saved: true, count: audience.count, count_words: audience.count_words }
        end
        format.html do
          if params[:review].present?
            redirect_to edit_superadmin_scouting_report_path(@email, review: 1)
          else
            redirect_to edit_superadmin_scouting_report_path(@email), notice: "Draft saved."
          end
        end
      end
    end

    def destroy
      return redirect_to(superadmin_scouting_report_path(@email)) unless @email.draft?

      @email.destroy!
      redirect_to superadmin_scouting_reports_path, notice: "Draft deleted."
    end

    # A picture for a feature or image block: kept on the issue, and the
    # block names it by its number.
    def image
      file = params[:image]
      return render(json: { error: "Choose a picture." }, status: :unprocessable_entity) unless file.respond_to?(:content_type)
      return render(json: { error: "Use a PNG, JPEG, GIF, or WebP picture." }, status: :unprocessable_entity) unless IMAGE_TYPES.include?(file.content_type)
      return render(json: { error: "Use a picture under 8 MB." }, status: :unprocessable_entity) if file.size > IMAGE_MAX
      return render(json: { error: "This issue can't be changed now." }, status: :unprocessable_entity) unless @email.draft?

      @email.images.attach(file)
      attachment = @email.images.attachments.order(:id).last
      render json: { id: attachment.blob_id, url: url_for(attachment.variant(resize_to_limit: [ 600, 600 ])) }
    end

    # The issue exactly as a reader gets it (the composer's preview frame):
    # as a reader with no organization chosen, or as the owner of one
    # (`follower_id` is the organization's id here); light or dark.
    def preview
      organization = params[:follower_id].present? ? Organization.find_by(id: params[:follower_id]) : nil
      message = ScoutingReportMailer.preview(@email, organization: organization, first_name: Current.user.person&.name.to_s.split.first,
                                                     dark: params[:dark].present?).message
      html = message.html_part ? message.html_part.body.decoded : message.body.decoded
      render html: html.html_safe, layout: false
    end

    # A test of the draft as it is now, to the superadmins unless others
    # are named. An issue can't go to anyone until one has been sent.
    def test
      addresses = params[:addresses].to_s.split(/[\s,;]+/)
      addresses = ScoutingReportSender.superadmin_addresses if addresses.compact_blank.empty?
      organization = params[:organization_id].present? ? Organization.find_by(id: params[:organization_id]) : nil
      sent_to = ScoutingReportSender.test!(@email, addresses: addresses, organization: organization, note: params[:note])
      redirect_to edit_superadmin_scouting_report_path(@email), notice: "A test is on its way to #{sent_to.to_sentence}."
    rescue ScoutingReportSender::Error => e
      redirect_to edit_superadmin_scouting_report_path(@email), alert: e.message
    end

    # The check before sending, drawn into the send window.
    def check
      render partial: "manage/follower_emails/check", locals: { check: ScoutingReportCheck.new(@email) }
    end

    # Send now, or at a set time (`send_at`, Central time).
    def deliver
      ScoutingReportSender.send!(@email, Current.user, at: send_at)
      if @email.scheduled?
        redirect_to superadmin_scouting_reports_path, notice: "Scheduled for #{@email.scheduled_at.in_time_zone(ZONE).strftime('%A, %B %-d at %-l:%M %p')}."
      else
        redirect_to superadmin_scouting_report_path(@email), notice: "The issue is sending to #{helpers.pluralize(helpers.number_with_delimiter(@email.recipient_count), 'person')}."
      end
    rescue ScoutingReportSender::Error => e
      redirect_to edit_superadmin_scouting_report_path(@email, review: 1), alert: e.message
    end

    def unschedule
      ScoutingReportSender.unschedule!(@email)
      redirect_to edit_superadmin_scouting_report_path(@email), notice: "The issue is back in drafts. Nothing was sent."
    end

    # A sent issue: what it did (ScoutingReportStats).
    def show
      return redirect_to(edit_superadmin_scouting_report_path(@email)) if @email.draft?

      @stats = ScoutingReportStats.new(@email)
      @failed = @email.follower_email_deliveries.where(status: "failed").includes(:organization, user: :default_person).order(:id).limit(50).to_a
    end

    private

    def set_email
      @email = FollowerEmail.scouting_reports.find(params[:id])
    end

    def answer_locked
      respond_to do |format|
        format.json { render json: { saved: false, error: "This issue can't be changed now." }, status: :unprocessable_entity }
        format.html { redirect_to superadmin_scouting_report_path(@email) }
      end
    end

    # The time typed into the send window, read as Central time. nil sends now.
    def send_at
      return nil unless params[:when] == "later" && params[:send_at].present?

      ActiveSupport::TimeZone[ZONE].parse(params[:send_at].to_s) || raise(ScoutingReportSender::Error, "Enter a date and time to send it.")
    rescue ArgumentError
      raise ScoutingReportSender::Error, "Enter a date and time to send it."
    end
  end
end
