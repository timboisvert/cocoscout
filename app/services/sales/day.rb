# frozen_string_literal: true

module Sales
  # One rep's day of program emails: how many may go, which follow-ups are
  # due, and which first emails are waiting for a person to read.
  #
  # At most 10 a day in a rep's first week, 15 in the second, 20, 25, then
  # 30, first emails and follow-ups together. Weekdays from 10:00 AM to 3:00
  # PM where the lead is, and nothing on a holiday.
  class Day
    MOST = [ 10, 15, 20, 25, 30 ].freeze
    HOURS = (10...15)
    # Two emails to one lead are never closer than this, however late one was.
    APART = 3.days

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

    def program_emails = SalesEmail.program.where(sales_rep: rep)
    def started_on = @started_on ||= program_emails.sent.minimum(:sent_at)&.to_date

    def most
      return 0 unless self.class.working?(date)

      weeks = started_on ? ((date - started_on.beginning_of_week).to_i / 7).clamp(0, MOST.size - 1) : 0
      MOST[weeks]
    end

    def sent_today = program_emails.where(status: %w[sent sending], sent_at: date.all_day).count
    def left = [ most - sent_today, 0 ].max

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

    def paused_programs = SalesProgram.where.not(paused_at: nil).select(:id)
  end
end
