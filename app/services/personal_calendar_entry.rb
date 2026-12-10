# frozen_string_literal: true

# What one of MyCalendar's dates looks like on a person's own calendar
# (Sync my calendar): the title ("Rising Stars · Magician · call 6:30, show
# 7:30"), the block, where it is, and a description that links back to
# CocoScout. The Google calendar and the private link both read it, so a
# date reads the same on either.
#
# Only what that person already sees in CocoScout goes in: their own role
# and times, never anyone else's, and no counts or money.
class PersonalCalendarEntry
  include Rails.application.routes.url_helpers

  NOTE = "From your CocoScout calendar. To see everything about this date, open it in CocoScout."
  # A date with no end of its own (a saved open mic) is given this long.
  DEFAULT_LENGTH = 2.hours
  # Google takes only a to v and digits in an event's id, so each kind of
  # date is one of those letters.
  ID_LETTERS = { "show" => "s", "course" => "c", "audition" => "a", "shift" => "h", "mic" => "m" }.freeze

  attr_reader :calendar, :event

  def initialize(calendar, event)
    @calendar = calendar
    @event = event
  end

  # Links go where the app's emails do.
  def default_url_options = Rails.application.config.action_mailer.default_url_options || {}

  def key = event[:key]
  def record = event[:record]

  # The event's id in Google, chosen here, so writing the same date twice
  # can never leave two events.
  def event_id
    kind, *rest = key.split("-")
    "cocomine#{ID_LETTERS.fetch(kind)}#{rest.join('t')}"
  end

  # The same date's id for a calendar that subscribes to the link.
  def uid = "#{key}@cocoscout.com"

  def title
    parts = case event[:type]
    when :show then [ kind_label, show_name, role, times_in_title ]
    when :course then [ event[:title], (event[:subtitle] if event[:kind] == "course_instructor") ]
    when :audition then [ "Audition", event[:title] ]
    when :shift then [ event[:subtitle].presence, event[:title] ]
    else [ "Open mic", event[:title] ]
    end
    parts.compact_blank.join(" · ")
  end

  # The block opens at the date's own time, or at the person's call time
  # when they're in the show and start blocks there.
  def starts_at
    start = event[:time]
    start = call_time if call_time && calendar.title_part?("start_at_call")
    start.in_time_zone(zone)
  end

  def ends_at
    finish = event[:ends] || (event[:time] + DEFAULT_LENGTH)
    [ finish, starts_at + 15.minutes ].max.in_time_zone(zone)
  end

  def place
    case record
    when Show
      location = record.location
      return (record.is_online ? "Online" : nil) unless location

      [ record.location_space&.name, location.full_address ].compact_blank.join(", ")
    when AuditionSession then record.location&.full_address
    when Shift then record.location_name
    when Mic then [ record.venue&.name, record.venue&.full_address ].compact_blank.join(", ")
    end.presence
  end

  def url
    path = event[:path]
    path.start_with?("/") ? "#{root_url.chomp('/')}#{path}" : path
  end

  # The lines under the title, as plain words: the calendar's own note
  # first, then the times and the role.
  def lines
    lines = [ NOTE ]
    if event[:type] == :show && event[:mine]
      times = [ "#{start_word.capitalize} time #{clock_long(event[:time])}" ]
      times.unshift("Call time #{clock_long(call_time)}") if call_time
      lines << times.join(" · ")
      lines << "You're in it as #{event[:role]}." if event[:role].present?
    end
    lines
  end

  # The event resource Google is sent. status: "confirmed" brings back an
  # event someone deleted in Google.
  def payload
    {
      summary: title,
      location: place,
      description: ([ "<b>#{ERB::Util.html_escape(NOTE)}</b>", %(<a href="#{ERB::Util.html_escape(url)}">Open it in CocoScout</a>), "" ] +
                    lines.drop(1).map { |line| ERB::Util.html_escape(line) }).join("<br>"),
      start: { dateTime: starts_at.iso8601, timeZone: zone_name },
      end: { dateTime: ends_at.iso8601, timeZone: zone_name },
      status: "confirmed",
      source: { title: "CocoScout", url: url },
      extendedProperties: { private: { cocoscout: key } }
    }.compact
  end

  def digest = Digest::SHA256.hexdigest(payload.to_json)

  # The same date for the private link (Ticketing::Calendar.ics).
  def ics
    { uid: uid, starts: starts_at, ends: ends_at, summary: title, location: place.to_s,
      description: (lines + [ url ]).join("\n"), url: url }
  end

  private

  def show? = record.is_a?(Show)

  # A show's clock is its organization's. Everything else is read in the
  # person's own zone as the app knows it.
  def zone
    @zone ||= begin
      organization = show? ? record.production&.organization : (record.organization if record.is_a?(Shift))
      ActiveSupport::TimeZone[organization&.time_zone.presence || TimeZones.default] || Time.zone
    end
  end

  def zone_name = zone.tzinfo.name
  def clock(time) = time.in_time_zone(zone).strftime("%-l:%M")
  def clock_long(time) = time.in_time_zone(zone).strftime("%-l:%M %P")
  def start_word = event[:event_type] == "show" ? "show" : "start"

  # The show's own name: the production's, with whatever the date was named
  # after it ("Rising Stars: Holiday Special").
  def show_name
    production = record.production.name
    custom = record.name_subtitle
    return production if custom.blank?

    custom.downcase.include?(production.downcase) ? custom : "#{production}: #{custom}"
  end

  # "Rehearsal" or "Meeting" at the front, never for a show, and not when
  # the name already says it.
  def kind_label
    return nil if event[:event_type].blank? || event[:event_type] == "show"

    label = EventTypes.labels[event[:event_type]] || event[:event_type].titleize
    label unless show_name.downcase.include?(label.downcase)
  end

  def role
    event[:role] if event[:mine] && calendar.title_part?("role")
  end

  # The person's call time, on the show's own day, when they're in it. Only
  # its clock is trusted (GoogleCalendarEntry#call_time says why): a clock
  # later than the show's is the night before, and nothing more than twelve
  # hours ahead of the show counts.
  def call_time
    return @call_time if defined?(@call_time)

    @call_time = nil
    return nil unless show? && event[:type] == :show && event[:mine] &&
                      record.call_time_enabled && record.call_time.present? && record.date_and_time.present?

    starts = record.date_and_time.in_time_zone(zone)
    typed = record.call_time.in_time_zone(zone)
    call = starts.change(hour: typed.hour, min: typed.min)
    call -= 1.day if call > starts
    @call_time = call if call < starts && starts - call <= 12.hours
  end

  # "call 6:30, show 7:30": only when there is a call time to tell apart
  # from the show's, since the calendar already shows when the block starts.
  def times_in_title
    return nil unless calendar.title_part?("call_time") && call_time

    "call #{clock(call_time)}, #{start_word} #{clock(event[:time])}"
  end
end
