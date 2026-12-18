# frozen_string_literal: true

# When a spot in a date's order goes on, and when a person is called (Tim,
# 2026-12-18: "this person goes on at this time ... and what their
# individual call time is"). A time is kept as minutes of the day and read
# against the date: a time earlier than the show's start is after midnight.
module SpotTimes
  module_function

  # "20:15" or "8:15 PM" to minutes of the day; nil for nothing or nonsense.
  def minute(words)
    text = words.to_s.strip
    return nil if text.empty?

    time = Time.zone.parse("2000-01-01 #{text}") rescue nil
    time && (time.hour * 60 + time.min)
  end

  def field(minute) = minute && format("%02d:%02d", minute / 60, minute % 60)

  def clock(minute)
    return nil unless minute

    Time.zone.local(2000, 1, 1, minute / 60, minute % 60).strftime("%-l:%M %p")
  end

  # A minute of the day as a moment on this date's night.
  def at(show, minute)
    return nil unless minute && show&.date_and_time

    start = show.date_and_time
    moment = start.beginning_of_day + minute.minutes
    moment < start - 6.hours ? moment + 1.day : moment
  end

  # "8:15 to 8:45 PM", "8:15 PM", or nil. A spot that holds a show reads
  # that show's own times.
  def words(role)
    if role.guest_show
      from = role.guest_show.date_and_time
      upto = role.guest_show.ends_at
      return [ from.strftime("%-l:%M %p"), (upto.strftime("%-l:%M %p") if upto && upto > from) ].compact.join(" to ").sub(/ (AM|PM) to (.+ \1)\z/, ' to \2')
    end
    return nil unless role.starts_minute

    [ clock(role.starts_minute), clock(role.ends_minute) ].compact.join(" to ").sub(/ (AM|PM) to (.+ \1)\z/, ' to \2')
  end

  # One person's night on one date: each thing they are cast in with its
  # time, their call, and the hours they are needed between.
  Night = Struct.new(:parts, :call, :own_call, :from, :upto, keyword_init: true) do
    def timed? = parts.any? { |part| part[:words] } || own_call
  end

  def night(show, person, roles: nil)
    roles ||= show.show_person_role_assignments.where(assignable_type: "Person", assignable_id: person.id).includes(:role).filter_map(&:role).uniq
    labels = ActAssignmentLabeler.labels(roles, show: show)
    parts = roles.reject(&:break?).zip(labels).sort_by { |role, _| [ role.starts_minute ? 0 : 1, at(show, role.starts_minute) || show.date_and_time, role.position ] }
                 .map { |role, label| { role: role, label: label, words: words(role) } }
    own = (CastCallTime.find_by(show_id: show.id, person_id: person.id)&.minute if show.own_call_times?)
    call = own ? at(show, own) : (show.call_time if show.respond_to?(:call_time_enabled) && show.call_time_enabled)
    starts = roles.filter_map { |role| at(show, role.starts_minute) }
    ends = roles.filter_map { |role| at(show, role.ends_minute || role.starts_minute) }
    whole = roles.any? && roles.all?(&:starts_minute)
    Night.new(parts: parts, call: call, own_call: own.present?,
              from: (whole ? [ call, starts.min ].compact.min : nil), upto: (whole && roles.all?(&:ends_minute) ? ends.max : nil))
  end

  # The spots of a date that goes by times, put in a new order: each takes
  # the start of the place it lands in. A spot with a length keeps it, and
  # the next one starts no earlier than it ends. A chosen show keeps its own
  # time and its place; show roles have no times.
  def self.retime!(show, ids)
    lineup = show.available_roles.reload.to_a.reject { |role| role.standing? || role.guest_show_id }
    places = lineup.map(&:starts_minute)
    moved = ids.filter_map { |id| lineup.find { |role| role.id == id } }
    return unless moved.size == lineup.size && places.compact.any?

    ends = nil
    moved.each_with_index do |role, index|
      length = (role.ends_minute - role.starts_minute) % 1440 if role.starts_minute && role.ends_minute
      start = places[index]
      # A place with no time stays without one, whatever ran before it
      if start.nil?
        role.update_columns(starts_minute: nil, ends_minute: nil)
        next ends = nil
      end
      start = ends if ends && at(show, start) < at(show, ends)

      role.update_columns(starts_minute: start, ends_minute: (length ? (start + length) % 1440 : nil))
      ends = length ? role.ends_minute : nil
    end
  end

  # A date that goes by times keeps its spots in the order of their times:
  # earliest first, the ones with no time after them, show roles untouched.
  # Only a date with an order of its own has times.
  def self.sort!(show)
    return unless show.order_by_times? && show.custom_roles.exists?

    standing, lineup = show.available_roles.reload.to_a.partition(&:standing?)
    timed, untimed = lineup.partition { |role| role.guest_show_id || role.starts_minute }
    timed = timed.sort_by { |role| [ role.guest_show ? role.guest_show.date_and_time : at(show, role.starts_minute), role.position ] }
    (standing + timed + untimed).each_with_index { |role, index| role.update_columns(position: index) unless role.position == index }
  end
end
