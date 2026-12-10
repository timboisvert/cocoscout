# frozen_string_literal: true

# Every night, every person with a Google calendar: the full pass with
# force, so the calendar is what CocoScout says whatever happened in Google,
# and whatever no change asked for (a group joined, a talent pool left) is
# caught up.
class PersonalCalendarNightlyJob < ApplicationJob
  queue_as :background

  def perform
    PersonalCalendar.on_google.pluck(:id).each do |calendar_id|
      PersonalCalendarSyncJob.perform_later(calendar_id, force: true)
    end
  end
end
