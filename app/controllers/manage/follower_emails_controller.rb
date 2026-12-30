# frozen_string_literal: true

require "csv"

module Manage
  # Writing and sending a newsletter, and what a sent one did. A new email
  # begins at a starting point (FollowerEmailStarts), is built from blocks in
  # the composer (saved as it is typed, with the preview beside it), and
  # "Review and send" opens the send window (who gets it, the check, the
  # exact email) whose Send posts deliver, now or at a set time.
  class FollowerEmailsController < ManageController
    include TicketingHelper

    IMAGE_TYPES = %w[image/png image/jpeg image/gif image/webp].freeze
    IMAGE_MAX = 8.megabytes
    TEST_ADDRESSES = 5

    PER_PAGE = 50

    before_action :set_email, except: %i[index start create compare]
    # Writing is the whole window (Tim, 2026-12-30).
    layout :full_screen_editor_layout, only: :edit

    # Every email: sent, scheduled, and drafts, in one table, newest first
    # by the time that matters for each (sent, set to send, last edited).
    def index
      emails = Current.organization.follower_emails.newsletters
      by_status = emails.group(:status).count
      @counts = { "sent" => by_status["sent"].to_i + by_status["sending"].to_i, "scheduled" => by_status["scheduled"].to_i, "drafts" => by_status["draft"].to_i }
      @show = params[:show].presence_in(@counts.keys)
      scope = case @show
      when "sent" then emails.where(status: %w[sending sent]).order(sent_at: :desc)
      when "scheduled" then emails.where(status: "scheduled").order(:scheduled_at)
      when "drafts" then emails.where(status: "draft").order(updated_at: :desc)
      else emails.order(Arel.sql("COALESCE(follower_emails.sent_at, follower_emails.scheduled_at, follower_emails.updated_at) DESC"))
      end
      @total = scope.count
      @pages = (@total / PER_PAGE.to_f).ceil
      @page = params[:page].to_i.clamp(1, [ @pages, 1 ].max)
      @emails = scope.offset((@page - 1) * PER_PAGE).limit(PER_PAGE).to_a
      # What each sent one did, counted as its own report counts it.
      @rows = FollowerEmailReport.compare(Current.organization, @emails.select { |email| %w[sending sent].include?(email.status) })
                                 .index_by { |row| row[:email].id }
      # A scheduled one goes to whoever is on its lists when it sends: how
      # many that is today.
      @would_send = @emails.select(&:scheduled?).to_h { |email| [ email.id, email.audience.recipient_count ] }
    end

    # How far ahead the new email page lists dates, and the choices its time
    # filter offers: [days, words]. nil is everything listed.
    START_AHEAD = 240.days
    START_WITHIN = [ [ 14, "The next 2 weeks" ], [ 42, "The next 6 weeks" ], [ 90, "The next 3 months" ], [ nil, "Everything coming up" ] ].freeze
    START_WITHIN_DEFAULT = 42

    # Where a new email begins (the redesign's page 15): the dates coming up
    # to tick, the templates, and the emails already sent to start from. A
    # page, never a draft: nothing is made until one is chosen.
    def start
      organization = Current.organization
      @list = organization.mailing_lists.active.find_by(id: params[:list_id])
      @segment = organization.segments.find_by(id: params[:segment_id])
      shows = Show.joins(:production).includes(:production, :ticket_listing, linked_show: :ticket_listing)
                  .where(productions: { organization_id: organization.id }, canceled: false)
      @upcoming_shows = shows.where(date_and_time: Time.current..START_AHEAD.from_now).order(:date_and_time).limit(120).to_a
      @recent_shows = shows.where(date_and_time: 45.days.ago..Time.current).order(date_and_time: :desc).limit(40).to_a
      @facts = @upcoming_shows.index_with { |show| EmailShowFacts.for(show, organization) }
      @suggestions = NewsletterSuggestions.for(organization)
      @templates = FollowerEmailStarts.templates(organization)
      @sent = organization.follower_emails.sent_or_sending.limit(12).to_a
    end

    # A new draft, aimed at a list or segment, laid out from the dates ticked
    # on the new email page, from a template, or copied from one already
    # sent. A POST, never a GET: the browser fetches links before they're
    # clicked, and a GET here saved a draft each time the pointer rested on
    # "New email".
    def create
      email = Current.organization.follower_emails.new(created_by: Current.user, status: "draft")
      list = Current.organization.mailing_lists.active.find_by(id: params[:list_id])
      segment = Current.organization.segments.find_by(id: params[:segment_id])
      main = MailingList.main_for!(Current.organization)
      email.targets = { "list_ids" => [ (list || (segment ? nil : main))&.id ].compact, "segment_ids" => [ segment&.id ].compact }
      from = params[:from_id].present? && Current.organization.follower_emails.newsletters.where.not(status: "draft").find_by(id: params[:from_id])
      if from
        FollowerEmailStarts.copy(email, from)
      else
        ticked = ticked_shows
        if ticked.any? && params[:start].blank?
          FollowerEmailStarts.from_shows(email, ticked)
        else
          show = announce_show || ticked.first
          start = params[:start].presence || (show ? "announce" : "plain")
          FollowerEmailStarts.lay_out(email, start, show: show)
        end
        email.suggestion_key = params[:suggestion_key].to_s.first(80).presence
        email.save!
      end
      redirect_to manage_edit_follower_email_path(email)
    end

    # Writing an email, in three steps on one address (the redesign's pages
    # 16, 18, and 20): 1 Design, 2 Send to, 3 Review and send. `step` names
    # the one to show; `review=1` is step 3, the way the pages that send a
    # manager back here have always said it.
    STEPS = [ [ "design", "Design" ], [ "to", "Send to" ], [ "review", "Review and send" ] ].freeze

    def edit
      return redirect_to(manage_follower_email_path(@email)) unless @email.draft?

      @waiting = NewsletterGuards.waiting?(@email)
      # Waiting for a look is an ordinary page: nothing is written there.
      full_screen_editor! unless @waiting
      @step = params[:review].present? ? "review" : params[:step].to_s.presence_in(STEPS.map(&:first)) || "design"
      @step = "design" if @waiting
      # A second send keeps its own audience: there is nothing to choose.
      @step = "review" if @step == "to" && @email.resend_of_id
      @allowance = FollowerEmailAllowance.new(Current.organization)
      @audience = @email.audience
      case @step
      when "design" then load_choices
      when "to" then load_audience_choices
      when "review"
        # The first send requests where replies go and a mailing address, once.
        @needs_details = !FollowerEmailSender.details?(Current.organization)
        @open_times = FollowerEmailOpenTimes.for(Current.organization)
      end
    end

    # Step 2 saves who gets it as it is chosen, and answers with the chips
    # and the arithmetic drawn again from what was kept.
    def audience
      return answer_locked(manage_follower_email_path(@email)) unless @email.draft?
      return answer_locked(manage_edit_follower_email_path(@email), "This email is waiting for a look. Take it back to edit it.") if NewsletterGuards.waiting?(@email)

      @email.targets = targets_from_params
      @email.save!
      load_audience_choices
      locals = { email: @email, audience: @email.audience, allowance: FollowerEmailAllowance.new(Current.organization) }
      render json: { saved: true,
                     chips: %w[to people out].index_with { |part| render_to_string(partial: "manage/follower_emails/audience_chips", formats: [ :html ], locals: locals.merge(part: part)) },
                     summary: render_to_string(partial: "manage/follower_emails/audience_summary", formats: [ :html ], locals: locals) }
    end

    # A follower to add by name or to leave out: found by name, or by the
    # start of an address the organization can see. A follower who is here
    # only through another organization's ticket sales is found by name
    # alone, so a search can never spell out an address that is kept hidden.
    def people
      render json: { people: followers_matching(params[:q]).map { |follower|
        { id: follower.id, name: follower.display_name, email: (follower.shown_email if follower.name.present?), note: (follower.subscribed? ? nil : "Unsubscribed") }
      } }
    end

    # "Is someone getting it?": each follower the words find, and why that
    # follower is in or out (FollowerEmailWhy, from the audience itself).
    def why
      audience = @email.audience
      render json: { people: followers_matching(params[:q], limit: 4).map { |follower|
        { id: follower.id, line: FollowerEmailWhy.audience(@email, follower, audience: audience), gets: audience.reason_for(follower).first }
      } }
    end

    # The email to write on (the editor's frame): the real layout and the
    # real block templates, drawn by the mailer.
    def canvas
      render html: canvas_html.html_safe, layout: false
    end

    # The composer saves as it is typed (a JSON answer, with the audience's
    # new count), and its buttons post the same form.
    def update
      return answer_locked(manage_follower_email_path(@email)) unless @email.draft?
      return answer_locked(manage_edit_follower_email_path(@email), "This email is waiting for a look. Take it back to edit it.") if NewsletterGuards.waiting?(@email)

      attrs = params.fetch(:follower_email, {}).permit(:subject, :preheader, :body)
      @email.assign_attributes(attrs)
      # The editor saves the words and who gets it apart, so a save without
      # an audience leaves the audience as it is.
      @email.targets = targets_from_params if audience_posted?
      if params.key?(:block_order) || params.key?(:blocks)
        @email.blocks = EmailBlocks.clean(@email, params[:blocks] || {}, params[:block_order])
      elsif params.key?(:show_ids) || attrs.key?(:body)
        # An email posted the way it was before blocks: its words, then its
        # shows. It is read as blocks from here (EmailBlocks.for).
        @email.blocks = [] if attrs.key?(:body)
        @email.show_ids = Show.joins(:production).where(productions: { organization_id: Current.organization.id }, id: Array(params[:show_ids])).pluck(:id)
      end
      @email.save!
      respond_to do |format|
        format.json do
          # The editor draws the email again from what was kept: the blocks
          # as they were cleaned, and the canvas the mailer makes of them.
          count = @email.audience.recipient_count
          render json: { saved: true, count: count, count_words: helpers.pluralize(helpers.number_with_delimiter(count), "person"),
                         blocks: @email.content_blocks.map { |block| block.except("legacy") }, canvas: canvas_html }
        end
        format.html do
          if params[:review].present?
            redirect_to manage_edit_follower_email_path(@email, review: 1)
          else
            redirect_to manage_edit_follower_email_path(@email, step: params[:step].presence), notice: "Draft saved."
          end
        end
      end
    end

    def destroy
      return redirect_to(manage_follower_email_path(@email)) unless @email.draft?

      @email.destroy!
      redirect_to manage_mailing_lists_path, notice: "Draft deleted."
    end

    # A picture for an image block: kept on the email, and the block names
    # it by its number.
    def image
      file = params[:image]
      return render(json: { error: "Choose a picture." }, status: :unprocessable_entity) unless file.respond_to?(:content_type)
      return render(json: { error: "Use a PNG, JPEG, GIF, or WebP picture." }, status: :unprocessable_entity) unless IMAGE_TYPES.include?(file.content_type)
      return render(json: { error: "Use a picture under 8 MB." }, status: :unprocessable_entity) if file.size > IMAGE_MAX
      return render(json: { error: "This email can't be changed now." }, status: :unprocessable_entity) unless @email.draft?

      @email.images.attach(file)
      attachment = @email.images.attachments.order(:id).last
      render json: { id: attachment.blob_id, url: url_for(attachment.variant(resize_to_limit: [ 600, 600 ])) }
    end

    # The email exactly as a follower gets it (for the preview's frames):
    # with a first name (the manager's own), without one (so the word for a
    # missing name shows), or as one follower; light or dark.
    def preview
      follower = params[:follower_id].present? ? Current.organization.followers.find_by(id: params[:follower_id]) : nil
      message = FollowerMailer.preview(@email, preview_first_name, follower: follower, dark: params[:dark].present?).message
      html = message.html_part ? message.html_part.body.decoded : message.body.decoded
      render html: html.html_safe, layout: false
    end

    # What the preview window shows (the redesign's page 19): the inbox's
    # lines and the email on a computer and on a phone, drawn again whenever
    # a switch changes or the window opens.
    def preview_window
      fill = { "first_name" => preview_first_name, "organization_name" => Current.organization.name }
      render partial: "manage/follower_emails/preview_body", locals: {
        email: @email, with_name: params[:name] != "without", dark: params[:dark].present?,
        subject: EmailFillIns.fill(@email.subject, fill), preheader: EmailFillIns.fill(@email.preheader, fill)
      }
    end

    # A test to up to five addresses, always the draft as it is now, with a
    # note when one was written.
    def test
      addresses = params[:addresses].to_s.split(/[\s,;]+/).map(&:strip).compact_blank
      # Step 3's own box: "To me" is a tick, and other addresses are added to it.
      if params.key?(:to_me)
        addresses.unshift(Current.user.email_address) if params[:to_me] == "1"
      elsif addresses.empty?
        addresses = [ Current.user.email_address ]
      end
      addresses = addresses.uniq { |address| address.downcase }
      bad = addresses.reject { |address| address.match?(URI::MailTo::EMAIL_REGEXP) }
      back = manage_edit_follower_email_path(@email, step: params[:step].to_s.presence_in(%w[to review]))
      return redirect_to(back, alert: "Tick \"To me\", or add an address for the test to go to.") if addresses.empty?
      return redirect_to(back, alert: "#{bad.to_sentence} #{bad.one? ? "isn't an email address" : "aren't email addresses"}.") if bad.any?
      return redirect_to(back, alert: "A test goes to #{TEST_ADDRESSES} addresses at most.") if addresses.size > TEST_ADDRESSES

      addresses.each { |address| FollowerMailer.test_email(@email, Current.user, to: address, note: params[:note]).deliver_later }
      redirect_to back, notice: "A test is on its way to #{addresses.to_sentence}."
    end

    # The check before sending, drawn into the send window.
    def check
      @check = FollowerEmailCheck.new(@email)
      render partial: "manage/follower_emails/checks", locals: { email: @email, check: @check }
    end

    # Send now, or at a set time (`send_at`, in the organization's time zone).
    def deliver
      at = send_at
      FollowerEmailSender.send!(@email, Current.user, buy_blocks: params[:buy_blocks].to_i, purchase_token: params[:purchase_token].presence, at: at)
      if NewsletterGuards.waiting?(@email)
        redirect_to manage_edit_follower_email_path(@email), notice: "This email is waiting for CocoScout to look at it. You are notified as soon as we have."
      elsif @email.scheduled?
        redirect_to manage_follower_email_path(@email), notice: "Scheduled for #{helpers.newsletter_time(@email.scheduled_at)}."
      else
        redirect_to manage_follower_email_path(@email), notice: "Sending to #{helpers.pluralize(helpers.number_with_delimiter(@email.recipient_count), 'person')}."
      end
    rescue FollowerEmailSender::Error => e
      redirect_to manage_edit_follower_email_path(@email, step: "review"), alert: e.message
    end

    # "Take it out", from the check on step 3: a date that sold out, has
    # passed, or was canceled leaves the email. A show's own block goes
    # whole; a row of several shows loses that one date.
    def take_out
      return answer_locked(manage_follower_email_path(@email)) unless @email.draft?
      return answer_locked(manage_edit_follower_email_path(@email), "This email is waiting for a look. Take it back to edit it.") if NewsletterGuards.waiting?(@email)

      blocks = Array(@email.blocks)
      block = blocks.find { |one| one["id"].to_s == params[:block_id].to_s }
      back = manage_edit_follower_email_path(@email, step: "review")
      return redirect_to(back) unless block

      show_id = params[:show_id].to_i
      kept = Array(block["show_ids"]).map(&:to_i) - [ show_id ]
      if block["type"] == "shows" && kept.any?
        blocks = blocks.map { |one| one.equal?(block) ? block.merge("show_ids" => kept) : one }
      else
        blocks -= [ block ]
      end
      @email.update!(blocks: blocks)
      show = Show.joins(:production).includes(:production).find_by(id: show_id.positive? ? show_id : block["show_id"], productions: { organization_id: Current.organization.id })
      name = show ? "#{show.secondary_name.presence || show.production.name} on #{show.date_and_time.strftime('%A, %B %-d')}" : "That block"
      redirect_to back, notice: "#{name} is out of the email."
    end

    # A scheduled email comes back to drafts, any time before it starts.
    def unschedule
      FollowerEmailSender.unschedule!(@email)
      redirect_to manage_edit_follower_email_path(@email), notice: "It is back in your drafts. Nothing was sent."
    end

    # A draft waiting for a look comes back to be edited.
    def take_back
      NewsletterGuards.take_back!(@email) if NewsletterGuards.waiting?(@email)
      redirect_to manage_edit_follower_email_path(@email), notice: "The email is back in your drafts."
    end

    # A second send, to the people the first reached who didn't open it: a
    # new draft with the same blocks, for a new subject.
    def resend
      return redirect_to(manage_follower_email_path(@email)) unless @email.sent?

      again = Current.organization.follower_emails.new(created_by: Current.user, status: "draft")
      FollowerEmailStarts.copy(again, @email)
      again.update!(resend_of: @email, targets: {})
      redirect_to manage_edit_follower_email_path(again), notice: "A new draft for the people who didn't open it. Give it a new subject."
    end

    def show
      return redirect_to(manage_edit_follower_email_path(@email)) if @email.draft?
      return render(:scheduled) if @email.scheduled?

      @counts = @email.counts
      @sales_rows = FollowerEmailSales.by_show(@email)
      @sales = FollowerEmailSales.for(Current.organization, [ @email ])[@email.id] || { tickets: 0, cents: 0 }
      @cost_cents = EmailCost.for_email(@email)
      @sold_elsewhere = FollowerEmailTickets.any_elsewhere?(@email.shows, Current.organization)
      @unsubscribed = Follower.where(id: @email.follower_email_deliveries.select(:follower_id), status: "unsubscribed")
                              .where("followers.unsubscribed_at >= ?", @email.sent_at).count
      @report = FollowerEmailReport.new(@email, query: params[:q], show: params[:show], page: params[:page])
      # The clicks, drawn on the email itself.
      @click_map = FollowerEmailClickMap.new(@email, report: @report)
      # How many readers each group under "Who got it" holds.
      @group_counts = FollowerEmailReport::SHOWS.keys.index_with { |key| FollowerEmailReport.new(@email, show: key).total }
      # When each reader on this page last opened any of the organization's emails.
      @last_opened = FollowerEmailDelivery.joins(:follower_email)
                                          .where(follower_id: @report.lines.map { |line| line.follower.id },
                                                 follower_emails: { organization_id: Current.organization.id, kind: "newsletter" })
                                          .group(:follower_id).maximum(:opened_at)
    end

    # The readers' lines as a spreadsheet: the organization's own followers
    # only. Followers who came through another organization's ticket sales
    # never leave CocoScout.
    def recipients
      return redirect_to(manage_follower_email_path(@email)) unless @email.sent? || @email.status == "sending"

      report = FollowerEmailReport.new(@email, query: params[:q], show: params[:show])
      stamp = ->(time) { time&.in_time_zone&.strftime("%Y-%m-%d %H:%M") }
      csv = CSV.generate do |rows|
        rows << [ "Name", "Email", "What happened", "Opened", "Clicked", "Tickets bought", "Ticket sales", "Unsubscribed since" ]
        report.download_lines.each do |line|
          rows << [ line.follower.name, line.follower.email, FollowerEmailReport.state_words(line), stamp.(line.delivery.opened_at), stamp.(line.delivery.clicked_at),
                    line.bought_tickets, format("%.2f", line.bought_cents / 100.0), (line.unsubscribed ? "Yes" : nil) ].map { |value| safe_cell(value) }
        end
      end
      send_data csv, filename: "#{@email.subject.to_s.parameterize.presence || 'email'}-readers.csv", type: "text/csv"
    end

    # All sent emails side by side.
    def compare
      @emails = Current.organization.follower_emails.sent_or_sending.limit(100).to_a
      @rows = FollowerEmailReport.compare(Current.organization, @emails)
    end

    private

    def set_email
      @email = Current.organization.follower_emails.newsletters.find(params[:id])
    end

    # A name that begins like a formula is kept as words when a spreadsheet
    # opens the file.
    def safe_cell(value)
      value.is_a?(String) && value.match?(/\A[=+\-@\t\r]/) ? "'#{value}" : value
    end

    def followers_matching(words, limit: 8)
      words = words.to_s.squish.first(80)
      return [] if words.length < 2

      like = "%#{Follower.sanitize_sql_like(words)}%"
      followers = Current.organization.followers
      own = followers.downloadable.where("followers.email ILIKE ?", "#{Follower.sanitize_sql_like(words)}%")
      followers.where("followers.name ILIKE ?", like).or(followers.where(id: own.select(:id)))
               .includes(:follower_sources).order(Arel.sql("LOWER(COALESCE(NULLIF(followers.name, ''), followers.email))")).limit(limit).to_a
    end

    # The first name a preview is drawn with: the manager's own, or none.
    PREVIEW_NAME = "Alex"

    def preview_first_name
      return "" if params[:name] == "without"

      Current.user.person&.name.to_s.split.first.presence || PREVIEW_NAME
    end

    def canvas_html
      message = FollowerMailer.canvas(@email).message
      message.html_part ? message.html_part.body.decoded : message.body.decoded
    end

    # How many single people an email may add, or leave out, by name.
    PEOPLE_BY_NAME = 200

    TARGET_PARAMS = %i[audience list_ids segment_ids ready bought_production_ids follower_ids exclude_list_ids exclude_segment_ids
                       exclude_follower_ids exclude_has_tickets exclude_quiet exclude_emailed_days].freeze

    def audience_posted? = TARGET_PARAMS.any? { |key| params.key?(key) }

    def answer_locked(path, alert = nil)
      respond_to do |format|
        format.json { render json: { saved: false, error: alert || "This email can't be changed now." }, status: :conflict }
        format.html { redirect_to path, alert: alert }
      end
    end

    def announce_show
      return nil if params[:show_id].blank?

      Show.joins(:production).includes(:production).find_by(productions: { organization_id: Current.organization.id }, id: params[:show_id])
    end

    # The dates ticked on the new email page: this organization's own, still
    # to come.
    def ticked_shows
      ids = Array(params[:show_ids]).map(&:to_i).select(&:positive?).first(30)
      return [] if ids.empty?

      Show.joins(:production).includes(:production)
          .where(productions: { organization_id: Current.organization.id }, id: ids, canceled: false).order(:date_and_time).to_a
    end

    # Who it goes to, from the composer's To section. A second send keeps
    # its own audience (the people who didn't open the first).
    def targets_from_params
      return @email.targets if @email.resend_of_id

      organization = Current.organization
      lists = organization.mailing_lists.active
      {
        "list_ids" => lists.where(id: Array(params[:list_ids])).pluck(:id),
        "segment_ids" => organization.segments.where(id: Array(params[:segment_ids])).pluck(:id),
        "ready" => Array(params[:ready]).map(&:to_s) & FollowerAudience::READY.keys,
        "bought_production_ids" => organization.productions.where(id: Array(params[:bought_production_ids])).pluck(:id),
        # Single people added by name, and single people left out.
        "follower_ids" => organization.followers.where(id: Array(params[:follower_ids]).first(PEOPLE_BY_NAME)).pluck(:id),
        "exclude_follower_ids" => organization.followers.where(id: Array(params[:exclude_follower_ids]).first(PEOPLE_BY_NAME)).pluck(:id),
        "exclude_list_ids" => lists.where(id: Array(params[:exclude_list_ids])).pluck(:id),
        "exclude_segment_ids" => organization.segments.where(id: Array(params[:exclude_segment_ids])).pluck(:id),
        "exclude_has_tickets" => params[:exclude_has_tickets].present?,
        "exclude_quiet" => params[:exclude_quiet].present?,
        "exclude_emailed_days" => params[:exclude_emailed_days].to_i.presence_in(FollowerAudience::EMAILED_DAYS)
      }.compact_blank
    end

    # The time typed into the send window, read in the organization's time
    # zone. nil sends now.
    def send_at
      return nil unless params[:when] == "later"

      # Step 3 posts a day and a time; the earlier send window posted both in one.
      words = params[:send_day].present? ? "#{params[:send_day]} #{params[:send_time].presence || '09:00'}" : params[:send_at].to_s
      return nil if words.blank?

      zone = ActiveSupport::TimeZone[Current.organization.time_zone.presence || "America/Chicago"]
      zone.parse(words) || raise(FollowerEmailSender::Error, "Enter a date and time to send it.")
    rescue ArgumentError
      raise FollowerEmailSender::Error, "Enter a date and time to send it."
    end

    # What step 2 offers: the lists and segments, and the productions with
    # ticket buyers among the followers.
    def load_audience_choices
      organization = Current.organization
      @lists = organization.mailing_lists.active.main_first.to_a
      # Everyone on each, the same number the arithmetic beside them starts
      # from; whoever can't be emailed is taken off there, in plain sight.
      @list_counts = MailingListMembership.where(mailing_list_id: @lists.map(&:id)).group(:mailing_list_id).count
      @segments = organization.segments.order(:name).to_a
      @segment_counts = @segments.to_h { |segment| [ segment.id, segment.followers.count ] }
      @productions = organization.productions.where(id: FollowerSource.joins(:follower).where(followers: { organization_id: organization.id }, kind: "checkout").select(:production_id))
                                 .order(:name).limit(200).to_a
      targets = @email.targets || {}
      @people = organization.followers.where(id: Array(targets["follower_ids"]) + Array(targets["exclude_follower_ids"])).includes(:follower_sources).index_by(&:id)
    end

    # What the Design step's pickers offer.
    def load_choices
      organization = Current.organization
      @lists = organization.mailing_lists.active.main_first.to_a
      @upcoming_shows = Show.joins(:production).includes(:production, :ticket_listing)
                            .where(productions: { organization_id: organization.id }, canceled: false)
                            .where(date_and_time: Time.current..).order(:date_and_time).limit(80).to_a
      chosen = @email.shows
      @show_choices = (chosen + @upcoming_shows.reject { |show| chosen.map(&:id).include?(show.id) })
      @courses = CourseOffering.joins(:production).includes(:production).where(productions: { organization_id: organization.id }).active.order(created_at: :desc).limit(40).to_a
      @images = @email.images.attachments.includes(:blob).index_by(&:blob_id)
    end
  end
end
