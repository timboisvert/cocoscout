# frozen_string_literal: true

module Sales
  # One rep's day of program emails: how many may go, which follow-ups are
  # due, and which first emails are waiting for a person to read.
  #
  # At most 10 a day to start, then 15, 20, 25, and 30. It goes up after a
  # week that sent at least half of what it could, so a quiet week is never
  # followed by a jump. A week's most is its working days' added up (Tim,
  # 2026-12-16: "stop andie from sending more in a week than is good").
  # First emails, follow-ups, and new emails the rep wrote by hand in the
  # inbox (SalesRep#hand_sent) all count; answers never do. Weekdays from 10:00 AM to 3:00
  # PM where the lead is, and nothing on a holiday.
  class Day
    MOST = [ 10, 15, 20, 25, 30 ].freeze
    HOURS = (10...15)
    # Two emails to one lead are never closer than this, however late one was.
    APART = 3.days
    # After this long without sending, the steps start over.
    REMEMBERS = 8.weeks

    attr_reader :rep, :date

    def initialize(rep, date = Date.current)
      @rep = rep
      @date = date
    end

    def self.working?(date)
      !date.saturday? && !date.sunday? && !holiday?(date)
    end

    def self.holiday?(date)
      year = date.year
      nth = ->(month, wday, count) { first = Date.new(year, month, 1); first + ((wday - first.wday) % 7) + ((count - 1) * 7) }
      memorial = Date.new(year, 5, 31).then { |last| last - ((last.wday - 1) % 7) }
      thanksgiving = nth[11, 4, 4]
      [ Date.new(year, 1, 1), nth[1, 1, 3], nth[2, 1, 3], memorial, Date.new(year, 6, 19), Date.new(year, 7, 4), nth[9, 1, 1], nth[10, 1, 2],
        Date.new(year, 11, 11), thanksgiving, thanksgiving + 1, Date.new(year, 12, 24), Date.new(year, 12, 25), Date.new(year, 12, 31) ].include?(date)
    end

    # That day, or the next one anybody works.
    def self.next_working(date)
      date += 1 until working?(date)
      date
    end

    def self.working_days(from, to) = (from..to).count { |day| working?(day) }

    def program_emails = SalesEmail.program.where(sales_rep: rep)
    def started_on = @started_on ||= program_emails.sent.minimum(:sent_at)&.to_date

    def most = self.class.working?(date) ? a_day : 0
    def week_most = a_day * self.class.working_days(date.beginning_of_week, date.end_of_week)

    def sent_today = by_day[date]
    def sent_this_week = sent_in_week(date)
    def week_left = [ week_most - sent_this_week, 0 ].max
    def left = [ most - sent_today, week_left ].min.clamp(0..)

    # Why no more can go out today, or nil.
    def full_because
      return if !self.class.working?(date) || left.positive?
      return "Today's limit of #{most} emails has been reached. More can go out on the next working day." if week_left.positive?

      more_on = self.class.next_working(date.next_week)
      "This week's limit of #{week_most} emails has been reached. More can go out on #{more_on.strftime('%A, %B %-d')}."
    end

    # Follow-ups that go by themselves, oldest first.
    def follow_ups
      @follow_ups ||= program_emails.where(status: "waiting", due_on: ..date).where("step > 1").joins(:lead)
                                    .where("leads.emails_wait_until IS NULL OR leads.emails_wait_until <= ?", date)
                                    .where(leads: { stage: Lead::WRITTEN_TO }).where.not(leads: { sales_program_id: paused_programs })
                                    .includes(lead: %i[sales_program main_contact]).order(:due_on, :step, :id).to_a
    end

    def approved = @approved ||= program_emails.where(status: "approved", step: 1).includes(lead: %i[sales_program main_contact]).order(:approved_at).to_a
    def held = @held ||= program_emails.where(status: "held").includes(lead: :sales_program).order(:due_on).to_a

    # First emails there is room for that nobody has read yet: the leads
    # chosen first, in the order of the programs.
    def to_read
      @to_read ||= begin
        room = [ left - follow_ups.size - approved.size, 0 ].max
        room.zero? ? [] : waiting_to_start.limit(room).to_a
      end
    end

    def waiting_to_start
      skipped = SalesEmail.program.where(step: 1).where("status <> 'skipped' OR due_on > ?", date).select(:lead_id)
      never = LeadContact.where(email: SalesStop.select(:email)).or(LeadContact.where(email: EmailSuppression.select(:email))).select(:lead_id)
      Lead.where(stage: "chosen", sales_rep: rep).with_email.where.not(id: skipped).where.not(id: never)
          .where("leads.emails_wait_until IS NULL OR leads.emails_wait_until <= ?", date)
          .joins(:sales_program).merge(SalesProgram.where(starts_on: ..date, paused_at: nil))
          .includes(:sales_program, :main_contact).order("sales_programs.position", :chosen_at, :id)
    end

    private

    # How many may go out on a working day this week.
    def a_day
      @a_day ||= begin
        step = 0
        monday = [ started_on, date - REMEMBERS ].max.beginning_of_week if started_on
        while monday && monday < date.beginning_of_week
          could = MOST[step] * self.class.working_days([ monday, started_on ].max, monday.end_of_week)
          step += 1 if step < MOST.size - 1 && sent_in_week(monday) * 2 >= could
          monday += 7
        end
        MOST[step]
      end
    end

    def sent_in_week(day) = by_day.sum { |on, count| on.in?(day.all_week) ? count : 0 }

    # Every email that began a conversation, or followed one up, by the day.
    def by_day
      @by_day ||= begin
        from = (date - REMEMBERS).beginning_of_week
        ours = SalesEmail.where(sales_rep: rep, status: %w[sent sending], sent_at: from.beginning_of_day..)
        ours = ours.program.or(ours.where(kind: "answer").where("gmail_message_id = gmail_thread_id"))
        counts = Hash.new(0).merge(ours.pluck(:sent_at).map(&:to_date).tally)
        rep.hand_sent.each { |day, count| counts[Date.iso8601(day)] += count }
        counts
      end
    end

    def paused_programs = SalesProgram.where.not(paused_at: nil).select(:id)
  end
end
