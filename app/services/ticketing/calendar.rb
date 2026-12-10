# frozen_string_literal: true

module Ticketing
  # "Add to calendar": one .ics file with an event per date (a show, or every
  # session of a course). events: [{ uid:, starts:, ends:, summary:,
  # location:, description: }], each with a url: if it has a page.
  #
  # name: makes it a calendar someone subscribes to (Sync my calendar's
  # private link) and not a file of events to add once: the calendar is
  # named, and told how often to come back for changes.
  module Calendar
    def self.ics(events, name: nil, refresh: nil)
      stamp = ->(time) { time.utc.strftime("%Y%m%dT%H%M%SZ") }
      escape = ->(text) { text.to_s.gsub(/[\;,]/) { |c| "\\#{c}" }.gsub("\n", "\\n") }
      lines = [ "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//CocoScout//Tickets//EN" ]
      lines.concat([ "CALSCALE:GREGORIAN", "METHOD:PUBLISH", "NAME:#{escape.call(name)}", "X-WR-CALNAME:#{escape.call(name)}" ]) if name
      if refresh
        minutes = (refresh / 60).to_i
        lines.concat([ "REFRESH-INTERVAL;VALUE=DURATION:PT#{minutes}M", "X-PUBLISHED-TTL:PT#{minutes}M" ])
      end
      events.each do |event|
        lines.concat([
          "BEGIN:VEVENT", "UID:#{event[:uid]}", "DTSTAMP:#{stamp.call(Time.current)}",
          "DTSTART:#{stamp.call(event[:starts])}", "DTEND:#{stamp.call(event[:ends])}",
          "SUMMARY:#{escape.call(event[:summary])}", "LOCATION:#{escape.call(event[:location])}",
          "DESCRIPTION:#{escape.call(event[:description])}"
        ])
        lines << "URL:#{event[:url]}" if event[:url].present?
        lines << "END:VEVENT"
      end
      (lines << "END:VCALENDAR").join("\r\n")
    end

    # Where a show is, the way a calendar wants it.
    def self.place(show)
      [ show.location&.name, show.location&.address1, show.location&.city ].compact_blank.join(", ")
    end
  end
end
