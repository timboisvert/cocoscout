# frozen_string_literal: true

# A course's price by period ends a number of days before each run's first
# session, never on a fixed date (Tim, 2026-12-10: "if we run another run, I
# don't want it to say January third, it should be like April"). A run's own
# period can still end on a date.
#
# Each course period that ends on a date is counted against the run the date
# was set for: the run using the course's prices whose first session is the
# soonest on or after that date. So that run's students see the same last
# day as before. With no such run, the course's latest run; with no run at
# all, 28 days. A course period's fixed first day goes too: a course's
# period starts when registration opens or when the period before it ends.
# SQL only, so no app code runs here.
class CoursePeriodsCountInDays < ActiveRecord::Migration[8.1]
  DEFAULT_DAYS = 28

  def up
    periods = select_all(<<~SQL.squish).to_a
      SELECT course_price_periods.id, course_price_periods.production_id, course_price_periods.ends_on, organizations.time_zone
      FROM course_price_periods
      JOIN productions ON productions.id = course_price_periods.production_id
      JOIN organizations ON organizations.id = productions.organization_id
      WHERE course_price_periods.ends_on IS NOT NULL
    SQL
    periods.each do |period|
      zone = ActiveSupport::TimeZone[period["time_zone"].to_s] || ActiveSupport::TimeZone["UTC"]
      ends_on = period["ends_on"].to_date
      firsts = select_all(<<~SQL.squish).to_a.filter_map { |row| first_day(row["first_at"], zone) }
        SELECT MIN(shows.date_and_time) AS first_at FROM course_offerings
        JOIN shows ON shows.course_offering_id = course_offerings.id
        WHERE course_offerings.production_id = #{period['production_id'].to_i} AND course_offerings.own_prices = FALSE
        GROUP BY course_offerings.id
      SQL
      first = firsts.select { |day| day >= ends_on }.min || firsts.max
      days = first ? [ (first - ends_on).to_i, 0 ].max : DEFAULT_DAYS
      execute("UPDATE course_price_periods SET ends_days_before = #{days}, ends_on = NULL WHERE id = #{period['id'].to_i}")
    end
    execute("UPDATE course_price_periods SET starts_on = NULL WHERE production_id IS NOT NULL AND starts_on IS NOT NULL")
  end

  # The dates are not kept, and a period counted in days still works.
  def down; end

  private

  def first_day(value, zone)
    return nil if value.nil?

    time = value.is_a?(String) ? ActiveSupport::TimeZone["UTC"].parse(value) : value
    time.in_time_zone(zone).to_date
  end
end
