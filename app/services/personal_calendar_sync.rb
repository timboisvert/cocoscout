# frozen_string_literal: true

# Keeps one person's Google calendar as CocoScout says it is (Sync my
# calendar; Tim, 2026-12-10: "you know how we do like a calendar integration
# on the production side. I want to do the exact same thing"). It is
# GoogleCalendarSync for a person: one direction, CocoScout writes and
# Google shows.
#
#   - something of theirs changes → their calendar is gone over a moment
#     later (PersonalCalendar#request_sync!), and only what changed is written
#   - a date is canceled, or they're no longer in it → its event goes
#   - every night → every coming event is written again, so anything edited
#     or deleted in Google is put back
#
# Only from now on: a date that has already started is never written,
# written again, or taken off. A date that hasn't changed costs no call:
# each event's digest is kept.
class PersonalCalendarSync
  # Google refuses a burst of writes to one calendar, so a pass leaves a
  # beat between events, and a refused call waits longer each time.
  PACE = 0.25
  BACK_OFF = [ 2, 4, 8, 16, 32 ].freeze
  # How far ahead a person's calendar is kept: as far as Home's goes.
  AHEAD = 12.months

  attr_reader :calendar

  def self.for(calendar_id)
    calendar = PersonalCalendar.on_google.find_by(id: calendar_id)
    new(calendar) if calendar&.calendar_id && calendar.refresh_token.present?
  end

  def initialize(calendar)
    @calendar = calendar
  end

  # On connecting: the calendar CocoScout made the last time, if this Google
  # account still has it, or else a new one. :kept or :made.
  def take_calendar!(previous_id)
    kept = previous_id && earlier_calendar(previous_id)
    unless kept
      create_calendar!
      return :made
    end

    calendar.update!(settings: calendar.settings.merge("calendar_id" => kept["id"], "calendar_name" => kept["summary"]))
    :kept
  end

  # The calendar CocoScout makes on connecting. Development's says so, so a
  # test connection is never taken for the real one.
  def create_calendar!
    name = "#{PersonalCalendar::NAME}#{' (dev)' if Rails.env.development?}"
    made = api.create_calendar(summary: name, time_zone: Time.zone.tzinfo.name,
                               description: "Kept by CocoScout. To change what goes on it, open Sync my calendar in CocoScout.")
    calendar.update!(settings: calendar.settings.merge("calendar_id" => made["id"], "calendar_name" => name))
  end

  # Everything, written or removed as needed. force: write every coming
  # event again whether or not CocoScout thinks it changed.
  def sync_all!(force: false)
    rows = calendar.events.index_by(&:key)
    wanted = calendar.entries(from: Time.current, to: AHEAD.from_now).index_by(&:key)

    wanted.each do |key, entry|
      pause(PACE) if write(entry, rows[key], force: force)
    end
    (rows.keys - wanted.keys).each do |key|
      # What has started stays as Google has it; its row is no longer needed.
      next rows[key].destroy! if rows[key].over?

      remove(rows[key])
      pause(PACE)
    end
    sweep_strays!(wanted.values)
    calendar.record_success!
  rescue GoogleCalendarApi::Unauthorized
    calendar.record_error!("Google no longer lets CocoScout in. Connect Google Calendar again.")
  rescue GoogleCalendarApi::NotFound
    calendar.record_error!("The calendar CocoScout made is gone from Google. Disconnect, then connect again to make a new one.")
  rescue GoogleCalendarApi::RateLimited
    calendar.record_error!("Google requested that CocoScout slow down. The rest of your dates will be added in a few minutes.")
    raise
  rescue GoogleCalendarApi::Error => e
    calendar.record_error!(e.message)
    raise
  end

  private

  # Whether Google was called.
  def write(entry, row, force: false)
    digest = entry.digest
    return false if row && row.digest == digest && !force

    event = patiently { row ? update_or_insert(row, entry) : insert(entry) }
    row ||= calendar.events.find_or_initialize_by(key: entry.key)
    row.update!(external_id: event["id"], digest: digest, starts_at: entry.starts_at, synced_at: Time.current)
    true
  end

  # The event goes in under an id of our choosing. If Google already has
  # that id (an earlier pass wrote it and never got to note it), it's
  # written over.
  def insert(entry)
    api.insert_event(calendar.calendar_id, entry.payload.merge(id: entry.event_id))
  rescue GoogleCalendarApi::Conflict
    api.update_event(calendar.calendar_id, entry.event_id, entry.payload)
  end

  # The event may have been purged from Google entirely: then it's made anew.
  def update_or_insert(row, entry)
    api.update_event(calendar.calendar_id, row.external_id, entry.payload)
  rescue GoogleCalendarApi::NotFound
    insert(entry)
  end

  def remove(row)
    patiently { api.delete_event(calendar.calendar_id, row.external_id) }
    row.destroy!
  end

  # Our own events on Google that nothing stands behind any more: written
  # before a disconnect (which forgets every row), on a calendar kept from
  # an earlier connection. Only CocoScout's ids, and only dates that
  # haven't started.
  def sweep_strays!(entries)
    keep = entries.map(&:event_id).to_set
    keep.merge(calendar.events.pluck(:external_id))
    page = nil
    loop do
      body = patiently { api.list_events(calendar.calendar_id, time_min: Time.current, page_token: page) }
      Array(body["items"]).each do |event|
        id = event["id"].to_s
        next unless id.start_with?("cocomine") && !keep.include?(id) && event["status"] != "cancelled"
        next unless (starts = event.dig("start", "dateTime")) && Time.zone.parse(starts) > Time.current

        patiently { api.delete_event(calendar.calendar_id, id) }
        pause(PACE)
      end
      break if (page = body["nextPageToken"].presence).nil?
    end
  end

  # The earlier calendar, if Google still lets this account at it.
  def earlier_calendar(id)
    found = api.get_calendar(id)
    found if found["id"].present?
  rescue GoogleCalendarApi::RateLimited
    raise
  rescue GoogleCalendarApi::Error
    nil
  end

  # Google said slow down: wait, longer each time, then give up to the
  # job's own retry, which picks up where this pass stopped.
  def patiently
    waits = BACK_OFF.dup
    begin
      yield
    rescue GoogleCalendarApi::RateLimited
      raise if waits.empty?

      pause(waits.shift)
      retry
    end
  end

  def pause(seconds) = sleep(seconds)

  # Google's access tokens last an hour: a fresh one when this one is
  # nearly spent, kept for the next job.
  def api
    if calendar.token_expires_at.nil? || calendar.token_expires_at < 2.minutes.from_now
      fresh = GoogleCalendarApi.refresh(calendar.refresh_token)
      calendar.update!(tokens: calendar.tokens.merge(fresh))
      @api = nil
    end
    @api ||= GoogleCalendarApi.new(calendar.access_token)
  end
end
