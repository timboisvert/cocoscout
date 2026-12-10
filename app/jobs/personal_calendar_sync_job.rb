# frozen_string_literal: true

# One person's Google calendar, brought up to date (Sync my calendar): a
# moment after something of theirs changed, on connecting, on Sync now, when
# they change a switch, and every night with force.
class PersonalCalendarSyncJob < ApplicationJob
  queue_as :background
  # One pass at a time for a calendar: two at once would each write the same
  # dates, and together trip Google's limit.
  limits_concurrency to: 1, key: ->(calendar_id, *) { "personal-calendar-#{calendar_id}" },
                     group: "PersonalCalendar", duration: 30.minutes
  retry_on GoogleCalendarApi::RateLimited, wait: 5.minutes, attempts: 6
  retry_on GoogleCalendarApi::Error, wait: :polynomially_longer, attempts: 3

  def perform(calendar_id, force: false)
    # The ask is answered from here on: anything that changes while this
    # pass runs asks again.
    PersonalCalendar.where(id: calendar_id).update_all(sync_requested_at: nil)
    PersonalCalendarSync.for(calendar_id)&.sync_all!(force: force)
  end
end
