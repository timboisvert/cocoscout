# frozen_string_literal: true

# Sync my calendar's private link (/calendar/<token>.ics): one person's
# CocoScout dates, for Apple Calendar, Outlook, or any other calendar to
# subscribe to. The calendar comes back for it by itself, so it is written
# fresh on every read from the same list Home draws (MyCalendar). No
# sign-in: the token is the key, and "Make a new link" changes it.
class CalendarFeedsController < ApplicationController
  allow_unauthenticated_access
  rate_limit to: 30, within: 1.minute, by: -> { params[:token].to_s.first(64) }

  # A month back, so a calendar that has just subscribed shows what was on
  # last week, and as far ahead as Home's calendar goes.
  BEHIND = 1.month
  AHEAD = 12.months

  def show
    calendar = PersonalCalendar.find_by(feed_token: params[:token].to_s)
    return head :not_found unless calendar

    entries = calendar.entries(from: BEHIND.ago, to: AHEAD.from_now)
    calendar.update_column(:feed_read_at, Time.current)
    response.headers["Cache-Control"] = "private, no-store"
    send_data Ticketing::Calendar.ics(entries.map(&:ics), name: PersonalCalendar::NAME, refresh: 1.hour),
              filename: "cocoscout.ics", type: "text/calendar; charset=utf-8", disposition: "inline"
  end
end
