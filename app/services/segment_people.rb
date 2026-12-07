# frozen_string_literal: true

# What a segment's pages say about each person in it: the last date that
# person had tickets to, how many dates that person bought, and a line for "A few of them"
# ("Came to Boylesque in October and Burly-Oke in August"). Read for one
# page of followers at a time, in two queries.
class SegmentPeople
  # zone: the organization's time zone, for the days it names.
  def initialize(followers, zone: nil, today: Date.current)
    @followers = followers.to_a
    @zone = zone.presence || Time.zone.name
    @today = today
  end

  # { follower id => "Boylesque, October 17" }
  def last_came
    @last_came ||= latest.transform_values { |rows| "#{rows.first[:name]}, #{day(rows.first[:at])}" }
  end

  # { follower id => how many dates }
  def shows
    @shows ||= FollowerSource.where(follower_id: ids, kind: "checkout").group(:follower_id)
                             .count(Arel.sql("DISTINCT COALESCE(follower_sources.show_id, -follower_sources.ticket_order_id)"))
  end

  # { follower id => "Came to Boylesque in October and Burly-Oke in August" },
  # or when the follower started following, for someone who has not bought.
  def lines
    @followers.to_h do |follower|
      rows = latest[follower.id]
      words = if rows.present?
        "Came to #{rows.first(2).map { |row| "#{row[:name]} in #{month(row[:at])}" }.join(' and ')}"
      else
        "Following since #{day(follower.created_at)}"
      end
      [ follower.id, words ]
    end
  end

  private

  def ids = @followers.map(&:id)

  # The dates each follower bought tickets to that have happened, newest
  # first, one per production: [{ name:, at: }]. A purchase recorded with
  # no date of its own goes by when it was bought.
  def latest
    @latest ||= begin
      at = "COALESCE(shows.date_and_time, follower_sources.occurred_at)"
      rows = FollowerSource.where(follower_id: ids, kind: "checkout").where.not(production_id: nil)
                           .joins(:production).left_joins(:show)
                           .where(Arel.sql("#{at} <= ?"), Time.current)
                           .order(Arel.sql("#{at} DESC"))
                           .pluck(:follower_id, "productions.name", Arel.sql(at))
      rows.each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |(follower_id, name, came_at), found|
        found[follower_id] << { name: name, at: came_at } unless found[follower_id].any? { |row| row[:name] == name }
      end
    end
  end

  def day(time) = time.in_time_zone(@zone).strftime(time.year == @today.year ? "%B %-d" : "%B %-d, %Y")
  def month(time) = time.in_time_zone(@zone).strftime(time.year == @today.year ? "%B" : "%B %Y")
end
