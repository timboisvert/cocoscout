# frozen_string_literal: true

module Sales
  # Reads a rep's inbox for the mail of their leads: replies, automatic
  # answers, and bounces. Anything else in it is never kept, and its words
  # are never read: only who it's from and which thread it's in.
  class Reader
    STOP = /\A\W*(stop|unsubscribe|remove me|take me off|please remove|do not (contact|email)|don'?t (contact|email))\b/i
    MONTHS = Date::MONTHNAMES.compact.map { |name| name.first(3) }.join("|")

    def initialize(rep)
      @rep = rep
    end

    def read!
      return unless @rep.inbox_connected?

      api = GmailApi.for(@rep)
      started = Time.current
      since = (@rep.inbox_checked_at || 2.days.ago) - 1.hour
      ids = api.list("after:#{since.to_i} -from:me")
      known = SalesEmail.where(gmail_message_id: ids.pluck("id")).pluck(:gmail_message_id).to_set
      ids.reverse_each { |found| take_in(api, found) unless known.include?(found["id"]) }
      count_hand_sent(api)
      @rep.update!(inbox_checked_at: started, inbox_error: nil)
    rescue GmailApi::Unauthorized
      @rep.update!(inbox_status: "error", inbox_error: "Google ended the connection. Connect the inbox again.")
    end

    private

    # New emails the rep wrote in the inbox itself, so the week's limit counts
    # them too. Only how many: the ones that began their thread. Gmail gives an
    # email written there another id than its thread's (the thread keeps the
    # draft's), so the thread says which came first. Today is counted again
    # each time, and the week's days once a day.
    def count_hand_sent(api)
      today = Date.current
      looked = @rep.inbox_checked_at&.to_date
      from = looked == today ? today : [ [ looked, today.beginning_of_week ].compact.min, today - 7 ].max
      counts = (from..today).to_h do |day|
        found = api.list("in:sent -to:me after:#{day.beginning_of_day.to_i} before:#{day.next_day.beginning_of_day.to_i}")
        ours = SalesEmail.where(gmail_message_id: found.pluck("id")).pluck(:gmail_message_id)
        by_hand = found.reject { |one| ours.include?(one["id"]) }.group_by { |one| one["threadId"] }
        [ day.iso8601, by_hand.count { |thread, written| written.pluck("id").include?(api.first_in_thread(thread)) } ]
      end
      @rep.hand_sent = @rep.hand_sent.merge(counts)
    end

    def take_in(api, found)
      headers = api.headers_of(found["id"]).dig("payload", "headers").to_a.to_h { |header| [ header["name"].to_s.downcase, header["value"].to_s ] }
      from = Mail::Address.new(headers["from"].to_s).address.to_s.downcase
      lead = lead_for(found["threadId"], from)
      return if lead.nil?

      message = api.message(found["id"])
      mail = message["mail"]
      words = Reader.words(mail)
      kind = kind_of(mail, from)
      email = lead.sales_emails.create!(
        kind: kind, status: "came_in", sales_rep: @rep, from_email: from, from_name: mail[:from]&.display_names&.first, to_email: @rep.inbox_email,
        subject: mail.subject.to_s.first(250), body: words, gmail_message_id: found["id"], gmail_thread_id: found["threadId"],
        message_id_header: mail.message_id, sent_at: message["internalDate"].present? ? Time.zone.at(message["internalDate"].to_i / 1000) : Time.current
      )
      send(:"#{kind}!", lead, email)
    rescue Mail::Field::ParseError, ActiveRecord::RecordNotUnique => e
      Rails.logger.warn("[Sales::Reader] message #{found['id']}: #{e.class}")
    end

    # By the thread it answers, or by who wrote it.
    def lead_for(thread, from)
      SalesEmail.where(gmail_thread_id: thread, status: "sent").first&.lead || LeadContact.find_by(email: from)&.lead
    end

    def kind_of(mail, from)
      return "bounce" if from.match?(/\A(mailer-daemon|postmaster)@/) || mail.content_type.to_s.include?("report-type=delivery-status") || mail.header["X-Failed-Recipients"]

      automatic = mail.header["Auto-Submitted"].to_s.then { |value| value.present? && !value.casecmp?("no") } || mail.header["X-Autoreply"] || mail.header["X-Autorespond"] ||
                  mail.header["Precedence"].to_s.match?(/auto_reply/i) || mail.subject.to_s.match?(/\A(automatic reply|auto(matic)?[- ]?(reply|response)|out of (the )?office)/i)
      automatic ? "automatic" : "received"
    end

    def received!(lead, email)
      return stop!(lead, email) if email.body.to_s.match?(STOP)

      lead.lead_contacts.create!(name: email.from_name, email: email.from_email) unless lead.lead_contacts.exists?(email: email.from_email)
      lead.won? ? lead.stop_emails! : lead.move_to!("talking", because: "Replied. The emails stopped.")
      SuperadminNotices.sales_reply(email)
    end

    def stop!(lead, email)
      email.update!(answered_at: Time.current)
      [ email.from_email, *lead.sales_emails.program.sent.distinct.pluck(:to_email) ].compact_blank.uniq.each { |address| SalesStop.stop!(address, reason: "asked", lead: lead) }
    end

    # "Out of office" doesn't stop the emails: they wait until the date
    # given, or a week.
    def automatic!(lead, email)
      back = Reader.date_in("#{email.subject} #{email.body}", email.sent_at.to_date)
      lead.update!(emails_wait_until: Day.next_working(back || (email.sent_at.to_date + 7)))
    end

    # It failed for good when it says so (a 5.x.x code), or on its second try.
    def bounce!(lead, email)
      address = lead.sales_emails.sent.where(gmail_thread_id: email.gmail_thread_id).order(:sent_at).last&.to_email || lead.email
      for_good = email.body.to_s.match?(/\b5\.\d{1,3}\.\d{1,3}\b|\b55\d\b|not found|does(n't| not) exist|unknown user|no such user/i)
      for_good ||= lead.sales_emails.where(kind: "bounce").count > 1
      return unless for_good && address.present?

      SalesStop.stop!(address, reason: "bounced", lead: lead)
      lead.note!("note", "#{address} bounced, so it is never written to again. Call them, or find another address.")
      Sender.check_bounces!
    end

    class << self
      # What they wrote, without our email quoted under it.
      def words(mail)
        part = mail.multipart? ? (mail.text_part || mail.html_part) : mail
        text = part ? part.decoded.to_s : ""
        text = text.dup.force_encoding(part.charset || "UTF-8").encode("UTF-8", invalid: :replace, undef: :replace) if part && !text.valid_encoding?
        text = Nokogiri::HTML(text.gsub(%r{<br\s*/?>|</p>|</div>}i, "\n")).text if part&.mime_type == "text/html"
        text = text.gsub(/\r\n?/, "\n")
        text = text.split(/^\s*(?:On .{5,200}? wrote:|-{2,} ?Original Message ?-{2,}|From: .+)\s*$/m, 2).first.to_s
        text.lines.reject { |line| line.start_with?(">") }.join.gsub(/\n{3,}/, "\n\n").strip.first(10_000)
      rescue ArgumentError, Encoding::UndefinedConversionError
        ""
      end

      # The day someone says they're back: "January 25", "1/25", or 2027-01-25.
      def date_in(text, today)
        found = text.scan(/\b(#{MONTHS})[a-z]*\.? (\d{1,2})\b/i).map { |month, day| [ Date.parse(month).month, day.to_i ] rescue nil }.compact +
                text.scan(%r{\b(\d{1,2})/(\d{1,2})(?:/\d{2,4})?\b}).map { |month, day| [ month.to_i, day.to_i ] }
        days = found.filter_map do |month, day|
          next unless Date.valid_date?(today.year, month, day)

          date = Date.new(today.year, month, day)
          date < today - 180 ? date.next_year : date
        end
        days.select { |date| date > today && date < today + 90 }.max
      end
    end
  end
end
