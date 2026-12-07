# frozen_string_literal: true

# When an organization's own emails were opened most, for the line under
# "Later" on step 3 of writing an email ("Your last 6 emails were opened
# most on Thursday mornings."). It reads the real opens of the last few
# emails the organization sent, in the organization's own time zone, and
# answers nothing until there are a few emails and enough opens to go by.
class FollowerEmailOpenTimes
  EMAILS = 6
  FEWEST_EMAILS = 3
  FEWEST_OPENS = 20
  # The parts of a day, by the hour each starts, and a time to suggest in each.
  PARTS = { "mornings" => [ 5, "10:00" ], "afternoons" => [ 12, "14:00" ], "evenings" => [ 17, "19:00" ], "nights" => [ 22, "22:00" ] }.freeze

  Found = Struct.new(:emails, :weekday, :part, keyword_init: true) do
    def day_name = Date::DAYNAMES[weekday]
    def words = "Your last #{emails} emails were opened most on #{day_name} #{part}."

    # A time of day to offer for an email sent then ("10:00").
    def time = PARTS.fetch(part).last

    # The next such day after today.
    def next_day(from = Date.current)
      ahead = (weekday - from.wday) % 7
      from + (ahead.zero? ? 7 : ahead)
    end
  end

  def self.for(organization)
    ids = organization.follower_emails.newsletters.where(status: "sent").order(sent_at: :desc).limit(EMAILS).pluck(:id)
    return nil if ids.size < FEWEST_EMAILS

    zone = ActiveSupport::TimeZone[organization.time_zone.presence || "Central Time (US & Canada)"] || Time.zone
    local = ActiveRecord::Base.sanitize_sql_array([ "(follower_email_deliveries.opened_at AT TIME ZONE 'UTC' AT TIME ZONE ?)", zone.tzinfo.name ])
    counts = FollowerEmailDelivery.where(follower_email_id: ids).where.not(opened_at: nil)
                                  .group(Arel.sql("EXTRACT(DOW FROM #{local})::int"), Arel.sql("EXTRACT(HOUR FROM #{local})::int")).count
    return nil if counts.values.sum < FEWEST_OPENS

    by_part = counts.each_with_object(Hash.new(0)) { |((weekday, hour), opens), all| all[[ weekday, part_of(hour) ]] += opens }
    (weekday, part), = by_part.max_by { |(day, name), opens| [ opens, -day, -PARTS.keys.index(name) ] }
    Found.new(emails: ids.size, weekday: weekday, part: part)
  end

  def self.part_of(hour)
    PARTS.keys.reverse.find { |name| hour >= PARTS[name].first } || "nights"
  end
end
