# frozen_string_literal: true

module Sales
  # Reminders to the rep and to superadmins (Tim, 2026-12-16). In the two
  # weeks before the first program starts, each working morning: write to
  # people you know, so the inbox is in use before any sales email goes. From
  # the week it starts, on the first working morning of each week: how many can
  # go out and who is waiting. Nothing when there is nothing to do.
  class Reminders
    PRIMING_WEEKS = 2

    def self.run!(today = Date.current)
      return unless Day.working?(today)

      reps = SalesRep.current.to_a
      (reps.presence || [ nil ]).each { |rep| new(rep, today).run! }
    end

    def initialize(rep, today)
      @rep = rep
      @today = today
      @first_day = SalesProgram.where(paused_at: nil).minimum(:starts_on)
    end

    def run!
      return if @first_day.nil? || Settings.paused?

      first_week = @first_day.beginning_of_week
      if @today >= first_week
        return unless @today == Day.next_working(@today.beginning_of_week)

        words = week_words
        SuperadminNotices.sales_reminder(@rep, kind: "sales_week", variables: { what: words }) if words
      elsif @today >= first_week - PRIMING_WEEKS.weeks && (@rep.nil? || day.week_left.positive?)
        SuperadminNotices.sales_reminder(@rep, kind: "sales_prime", variables: { so_far: so_far, first_day: @first_day.strftime("%A, %B %-d") })
      end
    end

    private

    def day = @day ||= Day.new(@rep, @today)

    def so_far
      return "The sales domain isn't set up in CocoScout yet." if Settings.host.nil?
      return "Add a sales rep in Sales settings, so CocoScout can count them." if @rep.nil?
      return "Connect #{@rep.first_name}'s inbox in Sales settings, so CocoScout can count them." unless @rep.inbox_connected?

      count = day.sent_this_week
      "#{count.zero? ? 'None have' : count == 1 ? '1 has' : "#{count} have"} gone out this week, and the most is #{day.week_most}."
    end

    def week_words
      last_day = Day.new(@rep, @today.end_of_week) if @rep
      waiting = last_day ? last_day.waiting_to_start.count : 0
      follow_ups = last_day ? last_day.follow_ups.size : 0
      to_choose = Lead.where(stage: "new").exists?
      return if Lead.exists? && waiting.zero? && follow_ups.zero? && !to_choose
      return "Sales emails can't go out yet. #{Settings.missing(@rep).first}" unless Settings.ready?(@rep)
      return "No leads are in Sales yet. Add a sheet of them, so the first emails can go out." unless Lead.exists?

      leads = waiting.zero? ? "No chosen leads are waiting for a first email" : "#{waiting} #{waiting == 1 ? 'lead is' : 'leads are'} waiting for a first email"
      automatic = follow_ups.zero? ? "no follow-ups are due" : "#{follow_ups} #{follow_ups == 1 ? 'follow-up is' : 'follow-ups are'} due"
      "Up to #{day.week_left} sales emails can go out this week. #{leads}, and #{automatic}."
    end
  end
end
