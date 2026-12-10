# frozen_string_literal: true

# Something a person's own calendar carries (Sync my calendar): a show, a
# role on it, a sign-up, a course registration, an audition, a shift. Any
# change to it reaches the Google calendars of the people it belongs to, a
# moment later.
#
# The model says whose it is in personal_calendar_whose, from what it
# already holds in memory: { person_ids: }, { group_ids: }, or one of the
# wider answers PersonalCalendarFanOutJob knows how to look up. While nobody
# has connected a Google calendar this costs one small query and nothing
# more. (The calendar sync deleted in August ran four queries on every show
# write to queue nothing; this must never do that.) The private link needs
# none of it: it is read fresh each time a calendar asks.
module KeptOnPersonalCalendars
  extend ActiveSupport::Concern

  included do
    after_commit :keep_personal_calendars
  end

  private

  def keep_personal_calendars
    return unless personal_calendar_change? && PersonalCalendar.any_on_google?

    whose = personal_calendar_whose.compact_blank
    PersonalCalendarFanOutJob.perform_later(whose.deep_stringify_keys) if whose.any?
  end

  # A model whose rows change for reasons no calendar shows says which
  # changes count.
  def personal_calendar_change? = true

  # A Person's or a Group's, now and before this change.
  def personal_calendar_owner(type, id, type_was = type, id_was = id)
    people = [ (id if type == "Person"), (id_was if type_was == "Person") ].compact.uniq
    groups = [ (id if type == "Group"), (id_was if type_was == "Group") ].compact.uniq
    { person_ids: people, group_ids: groups }
  end
end
