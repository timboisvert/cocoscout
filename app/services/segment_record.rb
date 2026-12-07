# frozen_string_literal: true

# A segment's daily record: who is in it as of the last count
# (SegmentMember, with the day each joined) and one row per day
# (SegmentDay) with the day's size and how many joined and left. It is what
# "41 joined, 17 left" and "In it since" are read from.
#
# `take!` is the daily count (SegmentDailyRecordJob): two statements that
# compare the rule's own query with the people on record, never a loop over
# followers. The first count of a segment is its starting point: everyone
# in it is on record from the day the rule was last set, and nobody counts
# as having joined. Changing a segment's rule clears its record
# (Segment#start_record_again), so it starts again at the next count.
class SegmentRecord
  WINDOW = 30

  def self.take!(segment, day: Date.current)
    connection = Segment.connection
    id = segment.id.to_i
    matched = segment.followers.select(:id).to_sql
    Segment.transaction do
      first = !SegmentDay.where(segment_id: id).exists?
      since = first ? [ (segment.rule_changed_at || segment.created_at).to_date, day ].min : day
      joined = connection.update(<<~SQL.squish)
        INSERT INTO segment_members (segment_id, follower_id, since)
        SELECT #{id}, matched.id, #{connection.quote(since)} FROM (#{matched}) matched
        ON CONFLICT (segment_id, follower_id) DO NOTHING
      SQL
      left = connection.delete("DELETE FROM segment_members WHERE segment_id = #{id} AND follower_id NOT IN (#{matched})")
      size = SegmentMember.where(segment_id: id).count
      connection.update(<<~SQL.squish)
        INSERT INTO segment_days (segment_id, day, size, joined_count, left_count)
        VALUES (#{id}, #{connection.quote(day)}, #{size}, #{first ? 0 : joined}, #{first ? 0 : left})
        ON CONFLICT (segment_id, day) DO UPDATE
        SET size = EXCLUDED.size, joined_count = segment_days.joined_count + EXCLUDED.joined_count,
            left_count = segment_days.left_count + EXCLUDED.left_count
      SQL
    end
  end

  # { segment id => Change } for the segments that have a record to compute
  # one from: at least two days of it.
  def self.changes(segments, today: Date.current)
    rows = SegmentDay.where(segment_id: segments.map(&:id), day: (today - WINDOW)..).order(:day)
                     .pluck(:segment_id, :day, :size, :joined_count, :left_count).group_by(&:first)
    rows.filter_map do |segment_id, days|
      next if days.size < 2

      later = days.drop(1)
      [ segment_id, Change.new(joined: later.sum { |day| day[3] }, left: later.sum { |day| day[4] }, since: days.first[1],
                               whole_window: days.first[1] <= today - WINDOW + 1) ]
    end.to_h
  end

  def self.change(segment, today: Date.current) = changes([ segment ], today: today)[segment.id]

  # { follower id => the day that follower joined }, for the followers on
  # record. Empty until the segment's record has two days in it: on the
  # first day everyone carries the same date, which says nothing.
  def self.since(segment, follower_ids)
    return {} unless SegmentDay.where(segment_id: segment.id).count >= 2

    SegmentMember.where(segment_id: segment.id, follower_id: follower_ids).pluck(:follower_id, :since).to_h
  end

  # joined and left over the days on record in the last 30; since: the
  # first of those days; whole_window: whether the record covers all 30.
  Change = Struct.new(:joined, :left, :since, :whole_window, keyword_init: true) do
    def net = joined - left

    # "24 more", "4 fewer", or "No change".
    def words
      return "No change" if net.zero?

      "#{ActiveSupport::NumberHelper.number_to_delimited(net.abs)} #{net.positive? ? 'more' : 'fewer'}"
    end
  end
end
