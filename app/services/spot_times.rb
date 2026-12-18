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

  # When a spot is needed, as minutes of the day: [from, upto]. Its own
  # time where each act has one; otherwise its segment's hours, which
  # everyone in the segment shares. A spot kept for a show holds the time
  # it was given. nil for a spot with no time at all.
  def span(role)
    # A time entered before a date said either way (its answer is nil) still counts.
    unsaid = role.order_segment_id.nil? && role.show && role.show[:order_by_times].nil?
    return [ role.starts_minute, role.ends_minute ] if role.starts_minute && (role.show_spot? || role.timed? || unsaid)

    # A show role put in a segment is needed for the segment's hours
    segment = role.order_segment
    [ segment.starts_minute, segment.ends_minute ] if segment&.starts_minute && (role.standing? || !segment.own_times?)
  end

  # "8:15 to 8:45 PM", "8:15 PM", or nil. A spot that holds a show reads
  # that show's own times: its place in this order never changes them.
  def words(role)
    if role.guest_show
      from = role.guest_show.date_and_time
      upto = role.guest_show.ends_at
      return [ from.strftime("%-l:%M %p"), (upto.strftime("%-l:%M %p") if upto && upto > from) ].compact.join(" to ").sub(/ (AM|PM) to (.+ \1)\z/, ' to \2')
    end
    from, upto = span(role)
    return nil unless from

    [ clock(from), clock(upto) ].compact.join(" to ").sub(/ (AM|PM) to (.+ \1)\z/, ' to \2')
  end

  # One person's night on one date: each thing they are cast in with its
  # time, their call, and the hours they are needed between. A part is
  # shared when its time is its segment's hours, not the act's own.
  Night = Struct.new(:parts, :call, :own_call, :from, :upto, keyword_init: true) do
    def timed? = parts.any? { |part| part[:words] } || own_call
  end

  def night(show, person, roles: nil)
    roles ||= show.show_person_role_assignments.where(assignable_type: "Person", assignable_id: person.id).includes(:role).filter_map(&:role).uniq
    labels = ActAssignmentLabeler.labels(roles, show: show)
    spans = roles.to_h { |role| [ role, span(role) || [] ] }
    parts = roles.reject(&:break?).zip(labels).sort_by { |role, _| [ spans[role][0] ? 0 : 1, at(show, spans[role][0]) || show.date_and_time, role.position ] }
                 .map { |role, label| { role: role, label: label, words: words(role), shared: (spans[role][0].present? && !role.show_spot? && role.order_segment.present? && (role.standing? || !role.order_segment.own_times?)) } }
    own = (CastCallTime.find_by(show_id: show.id, person_id: person.id)&.minute if show.own_call_times?)
    call = own ? at(show, own) : (show.call_time if show.respond_to?(:call_time_enabled) && show.call_time_enabled)
    starts = roles.filter_map { |role| at(show, spans[role][0]) }
    ends = roles.filter_map { |role| at(show, spans[role][1] || spans[role][0]) }
    whole = roles.any? && roles.all? { |role| spans[role][0] }
    Night.new(parts: parts, call: call, own_call: own.present?,
              from: (whole ? [ call, starts.min ].compact.min : nil), upto: (whole && roles.all? { |role| spans[role][1] } ? ends.max : nil))
  end

  # The spots that have times of their own, put in a new order: each takes
  # the start of the place it lands in. A spot with a length keeps it, and
  # the next one starts no earlier than it ends. A chosen show keeps its own
  # time and its place; show roles have no times. A date in segments is
  # re-timed one segment at a time, since nothing moves between them here.
  def self.retime!(show, ids)
    lineup = show.available_roles.reload.to_a.reject { |role| role.standing? || role.guest_show_id }
    groups = show.segmented? ? lineup.group_by(&:order_segment_id).values.select { |roles| roles.first.timed? } : (show.order_by_times? ? [ lineup ] : [])
    groups.each { |roles| retime_group!(show, roles, ids) }
  end

  def self.retime_group!(show, lineup, ids)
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

  # Keeps a date's own order in its places: show roles, then the acts
  # segment by segment. Where each act has a time, the earliest is first and
  # the ones with no time follow; where none does, they stay as they were
  # put. An act in no segment on a date that has them joins the last.
  def self.sort!(show)
    return unless show.custom_roles.exists?

    segments = show.order_segments.reload.to_a
    return unless segments.any? || show.order_by_times?

    known = segments.map(&:id)
    standing, lineup = show.available_roles.reload.to_a.partition { |role| role.standing? && !known.include?(role.order_segment_id) }
    by_time = ->(roles) {
      held, acts = roles.partition(&:standing?)
      timed, untimed = acts.partition { |role| role.guest_show_id || role.starts_minute }
      held + timed.sort_by { |role| [ role.guest_show ? role.guest_show.date_and_time : at(show, role.starts_minute), role.position ] } + untimed
    }
    ordered = if segments.any?
      stray = lineup.reject { |role| known.include?(role.order_segment_id) }
      stray.each { |role| role.update_columns(order_segment_id: segments.last.id) }
      segments.flat_map do |segment|
        rows = lineup.select { |role| role.order_segment_id == segment.id }
        segment.own_times? ? by_time.call(rows) : rows
      end
    else
      by_time.call(lineup)
    end
    (standing + ordered).each_with_index { |role, index| role.update_columns(position: index) unless role.position == index }
  end
end
