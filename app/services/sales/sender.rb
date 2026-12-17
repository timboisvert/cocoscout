# frozen_string_literal: true

module Sales
  # Sends through the rep's own inbox. Everything is checked again just
  # before each email goes: the stops, the lead's stage, the offer, and the
  # day's limit. One that can't go is held, with why, for a person to see.
  #
  # An email is marked "sending" before Google is asked, so if the answer is
  # lost it is never sent twice: it shows as failed, for a person to look.
  class Sender
    class NotReady < StandardError; end
    BOUNCES_IN = 100
    MOST_BOUNCES = 3

    def initialize(rep)
      @rep = rep
    end

    # The one email whose turn it is, if any. Spread through the day, so
    # they never go out together.
    def send_next!(now: Time.current)
      return if Settings.paused? || !Settings.ready?(@rep)

      email = @rep.with_lock { take_next(now) }
      deliver!(email) if email
    end

    # A first email someone read: its words are kept as they are now.
    def self.approve!(lead, rep, sentence:, by:)
      lead.update!(sentence: sentence, sales_rep: lead.sales_rep || rep)
      written = Composer.new(lead, rep).program_email(1)
      raise NotReady, written.problems.first if written.problems.any?
      raise NotReady, "#{lead.email} asked not to be emailed." if lead.stopped?

      email = lead.sales_emails.program.find_or_initialize_by(step: 1)
      raise NotReady, "That email already went out." if email.status.in?(%w[sending sent])

      email.update!(sales_rep: rep, status: "approved", subject: written.subject, body: written.body, to_email: lead.email, due_on: Date.current,
                    approved_by: by, approved_at: Time.current, held_because: nil)
      email
    end

    def self.skip_today!(lead, rep)
      email = lead.sales_emails.program.find_or_initialize_by(step: 1)
      return if email.status.in?(%w[sending sent])

      email.update!(sales_rep: rep, status: "skipped", due_on: Day.next_working(Date.current + 1))
    end

    # What a rep wrote from the lead's page. Goes now, in the same thread.
    def answer!(lead, body:, to:, new_thread: false, subject: nil, by: nil)
      raise NotReady, Settings.missing(@rep).last unless @rep.inbox_connected?
      raise NotReady, "Enter what you want to say." if body.blank?
      raise NotReady, "Write what is still in [brackets] before it goes." if body.match?(/\[[^\]]+\]/)
      raise NotReady, "#{to} asked not to be emailed." if SalesStop.stopped?(to)
      raise NotReady, "Choose who it goes to." unless to.to_s.match?(URI::MailTo::EMAIL_REGEXP)

      last = lead.sales_emails.where(status: %w[sent came_in]).where.not(gmail_thread_id: nil).order(:sent_at).last unless new_thread
      full = Day.new(@rep)
      raise NotReady, full.full_because || "This week's limit of #{full.week_most} emails has been reached." if last.nil? && full.week_left.zero?

      subject = subject.presence || (last ? "Re: #{last.subject.to_s.sub(/\ARe:\s*/i, '')}" : raise(NotReady, "Enter a subject."))
      email = lead.sales_emails.create!(kind: "answer", status: "sending", sales_rep: @rep, subject: subject, body: body.gsub(/\r\n?/, "\n").strip,
                                        to_email: to, from_email: @rep.inbox_email, from_name: @rep.sender_name, approved_by: by, sent_at: Time.current)
      hand_over!(email, Message.raw(email, @rep, after: last), thread: last&.gmail_thread_id)
      lead.sales_emails.to_answer.update_all(answered_at: Time.current)
      lead.sales_emails.where(kind: "answer", status: "draft").delete_all
      lead.move_to!("talking", by: by, because: "Answered.") if lead.stage.in?(%w[new chosen emailing not_now])
      email
    end

    # One to the rep themself, to see how it looks. No lead is written to.
    def test!(subject:, body:, footer:)
      raise NotReady, "Connect an inbox first." unless @rep.inbox_connected?

      email = SalesEmail.new(subject: "Test: #{subject}", body: body, to_email: @rep.inbox_email)
      GmailApi.for(@rep).send_message(Message.raw(email, @rep, footer: footer).to_s)
    end

    private

    def take_next(now)
      day = Day.new(@rep, now.to_date)
      return if day.left.zero? || too_soon?(day, now)

      (day.follow_ups + day.approved).each do |email|
        lead = email.lead
        local = now.in_time_zone(lead.zone)
        next unless Day.working?(local.to_date) && Day::HOURS.cover?(local.hour)
        next unless ready!(email, lead, now)

        email.update!(status: "sending", sent_at: now, to_email: lead.email, from_email: @rep.inbox_email, from_name: @rep.sender_name)
        return email
      end
      nil
    end

    # The day's emails across its five hours, with a little unevenness.
    def too_soon?(day, now)
      last = day.program_emails.where.not(sent_at: nil).maximum(:sent_at)
      last && now < last + (5.hours / day.most * (0.7 + (last.to_i % 60 / 100.0)))
    end

    def ready!(email, lead, now)
      if !lead.stage.in?(Lead::WRITTEN_TO) || lead.stopped?
        email.update!(status: "stopped")
        return false
      end
      return false if lead.sales_program.nil? || lead.sales_program.paused?
      return true if email.step == 1

      before = lead.sales_emails.program.sent.find_by(step: email.step - 1)
      return false if before.nil? || before.sent_at > now - Day::APART

      written = Composer.new(lead, @rep).program_email(email.step)
      if written.problems.any?
        email.update!(status: "held", held_because: written.problems.first)
        return false
      end
      email.assign_attributes(subject: written.subject, body: written.body)
      true
    end

    def deliver!(email)
      lead = email.lead
      composer = Composer.new(lead, @rep)
      first = lead.sales_emails.program.sent.find_by(step: 1)
      raw = Message.raw(email, @rep, footer: composer.footer, unsubscribe: Settings.url("/u/#{Unsubscribe.token(email.to_email)}"), after: first)
      hand_over!(email, raw, thread: first&.gmail_thread_id)
      went_out!(email, lead, composer)
    end

    def hand_over!(email, mail, thread:)
      answer = GmailApi.for(@rep).send_message(mail.to_s, thread_id: thread)
      email.update!(status: "sent", sent_at: Time.current, gmail_message_id: answer["id"], gmail_thread_id: answer["threadId"], message_id_header: mail.message_id)
    rescue GmailApi::Unauthorized => e
      email.update!(email.kind == "program" ? { status: email.step == 1 ? "approved" : "waiting", sent_at: nil } : { status: "failed", held_because: e.message })
      @rep.update!(inbox_status: "error", inbox_error: "Google ended the connection. Connect the inbox again.")
      raise NotReady, "Google ended the connection to #{@rep.first_name}'s inbox. Connect it again in Settings."
    rescue GmailApi::RateLimited
      # Google refused it, so it surely didn't go: its turn comes again.
      email.update!(status: email.kind == "answer" ? "failed" : (email.step == 1 ? "approved" : "waiting"), sent_at: nil, held_because: nil)
      raise NotReady, "Google asked us to slow down. Send it again in a few minutes."
    rescue StandardError => e
      email.update!(status: "failed", held_because: "Google did not confirm it went out: #{e.message}".first(250))
      raise NotReady, "Google did not confirm it went out. Look in the inbox before sending it again."
    end

    def went_out!(email, lead, composer)
      template = Texts.for_step(lead.sales_program, email.step)
      if email.step == 1
        (2..SalesProgram::STEPS).each do |step|
          lead.sales_emails.program.find_or_create_by!(step: step) do |next_one|
            next_one.assign_attributes(sales_rep: @rep, status: "waiting", due_on: Day.next_working(Date.current + SalesProgram::DAYS_AFTER.fetch(step)))
          end
        end
        lead.update!(stage: "emailing")
      end
      lead.update!(offer: Offer.current.kept, offered_at: Time.current) if lead.offer.blank? && composer.names_offer?(template)
    end

    # More than 3 bounces in the last 100 means something is wrong with the
    # addresses: everything stops until a person has looked.
    def self.check_bounces!
      last = SalesEmail.program.sent.order(sent_at: :desc).limit(BOUNCES_IN).pluck(:lead_id)
      bounced = SalesEmail.where(kind: "bounce", lead_id: last.uniq).distinct.count(:lead_id)
      Settings.pause!("#{bounced} of the last #{last.size} emails bounced. Find out why before any more go out.") if bounced > MOST_BOUNCES && !Settings.paused?
    end
  end
end
