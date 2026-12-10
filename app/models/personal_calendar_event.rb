# frozen_string_literal: true

# One event CocoScout keeps on a person's Google calendar (Sync my
# calendar): the date it stands for by MyCalendar's key, Google's id for it,
# when it starts, and a digest of what was last written there.
class PersonalCalendarEvent < ApplicationRecord
  belongs_to :personal_calendar

  validates :key, presence: true, uniqueness: { scope: :personal_calendar_id }

  # Already started: whatever Google says about it stays as it is.
  def over? = starts_at < Time.current
end
