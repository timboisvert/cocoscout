# frozen_string_literal: true

# What a registration costs on a day: the regular price, or the price of the
# period that covers the day (CoursePricePeriod). The one place the course
# page, checkout, the API, and reports ask; a registration is held at this
# price and remembers its name.
#
# A run uses its course's periods unless it has its own prices
# (CourseOffering#own_prices). A period whose last day is a number of days
# before the first session lands on a different date for each run.
class CoursePrices
  # period is nil at the regular price. last_day is the last day of the
  # period's price, and regular_cents what it costs after.
  Price = Data.define(:price_cents, :name, :period, :last_day, :regular_cents) do
    def period? = !period.nil?
  end

  Row = Data.define(:period, :first_day, :last_day) do
    def covers?(day) = (first_day.nil? || day >= first_day) && day <= last_day
  end

  Result = Data.define(:period, :error, :split) do
    def ok? = error.nil? && split.nil?
  end

  def self.current(offering, on: today(offering))
    # Pay what you can has no periods: the price is the minimum (Tim, 2026-12-19).
    if offering.pay_what_you_can?
      return Price.new(price_cents: offering.price_cents, name: nil, period: nil, last_day: nil, regular_cents: offering.price_cents)
    end

    row = schedule(offering).find { |r| r.covers?(on) }
    if row
      Price.new(price_cents: row.period.price_cents, name: row.period.name.presence, period: row.period, last_day: row.last_day,
                regular_cents: offering.price_cents)
    else
      Price.new(price_cents: offering.price_cents, name: nil, period: nil, last_day: nil, regular_cents: offering.price_cents)
    end
  end

  # The run's periods with the days they land on, soonest first. A period
  # that cannot be placed (days before a first session that isn't set) is
  # left out.
  def self.schedule(offering)
    first = first_session(offering)
    periods(offering).filter_map { |period| (last = period.last_day(first)) && Row.new(period: period, first_day: period.starts_on, last_day: last) }
                     .sort_by { |row| [ row.last_day, row.period.id.to_i ] }
  end

  def self.periods(offering)
    offering.own_prices? ? offering.price_periods.to_a : CoursePricePeriod.of_course(offering.production_id).to_a
  end

  def self.today(offering) = Time.current.in_time_zone(zone(offering.production.organization)).to_date

  def self.first_session(offering)
    offering.sessions.first&.date_and_time&.in_time_zone(zone(offering.production.organization))&.to_date
  end

  def self.zone(organization) = ActiveSupport::TimeZone[organization.time_zone.to_s] || Time.zone

  # "through Tuesday, March 3", or "until 14 days before the first session"
  # when there is no run to place it on.
  def self.days_words(period, first_session = nil)
    last = period.last_day(first_session)
    from = period.starts_on ? "from #{day_words(period.starts_on)} " : ""
    return "#{from}through #{day_words(last)}" if last
    return "#{from}through the day of the first session" if period.ends_days_before.to_i.zero?

    "#{from}until #{period.ends_days_before} #{'day'.pluralize(period.ends_days_before)} before the first session"
  end

  # A course's period in the words of its rule, which holds for every run:
  # "Ends 14 days before each run's first session".
  def self.rule_words(period, each_run: true)
    whose = each_run ? "each run's first session" : "the first session"
    return "Ends on the day of #{whose}" if period.ends_days_before.to_i.zero?

    "Ends #{period.ends_days_before} #{'day'.pluralize(period.ends_days_before)} before #{whose}"
  end

  # The runs a course's periods land on, soonest first: each live run that
  # uses the course's prices and has a first session, as [run, first day].
  def self.runs_using(production)
    production.course_offerings.where(status: CourseSetup::LIVE_STATUSES, own_prices: false)
              .filter_map { |run| (first = first_session(run)) && [ run, first ] }.sort_by { |_, first| first }
  end

  def self.day_words(day) = day.strftime(day.year == Date.current.year ? "%A, %B %-d" : "%A, %B %-d, %Y")

  # Adds a period to a course (a Production) or to one run (a
  # CourseOffering), or changes one. Two periods never cover the same day:
  # one that overlaps another is refused, and one that sits inside another
  # splits it in two once the person has confirmed the line in +split+.
  def self.save!(owner, attrs, period: nil, split: false)
    period ||= owner.is_a?(CourseOffering) ? CoursePricePeriod.new(course_offering: owner) : CoursePricePeriod.new(production: owner)
    period.assign_attributes(attrs)
    return Result.new(period: period, error: period.errors.full_messages.to_sentence, split: nil) unless period.valid?

    others = (owner.is_a?(CourseOffering) ? owner.price_periods : CoursePricePeriod.of_course(owner.id)).where.not(id: period.id).to_a
    days = first_sessions(owner)
    clash = others.find { |other| days.any? { |first| overlap?(period, other, first) } }
    return save_alone(period) if clash.nil?

    # Two periods with no first day are steps: the one that ends sooner
    # comes first, so only the same last day is a clash.
    if period.starts_on.nil? && clash.starts_on.nil?
      return Result.new(period: period, split: nil,
                        error: "#{clash.label} already ends on that day. Two prices can't end on the same day.")
    end
    unless days.all? { |first| inside?(period, clash, first) } && period.ends_on
      return Result.new(period: period, split: nil,
                        error: "These days overlap #{clash.label} (#{days_words(clash, days.first)}). Two prices can't cover the same day.")
    end
    line = "#{clash.label} covers these days. Adding this price splits it in two: #{clash.label} through #{day_words(period.starts_on - 1)}, and again from #{day_words(period.ends_on + 1)}."
    return Result.new(period: period, error: nil, split: line) unless split

    CoursePricePeriod.transaction do
      after = clash.dup
      after.update!(starts_on: period.ends_on + 1)
      clash.update!(ends_on: period.starts_on - 1, ends_days_before: nil)
      period.save!
    end
    Result.new(period: period, error: nil, split: nil)
  end

  def self.save_alone(period)
    period.save!
    Result.new(period: period, error: nil, split: nil)
  end

  # The first-session days a period is checked against: the run's own, or
  # for a course every live run that uses its prices. With none to go by, a
  # day a year out, so periods counted in days before still land in order.
  def self.first_sessions(owner)
    days = if owner.is_a?(CourseOffering) then [ first_session(owner) ]
    else owner.course_offerings.where(status: CourseSetup::LIVE_STATUSES, own_prices: false).filter_map { |run| first_session(run) }
    end
    days.compact.presence || [ Date.current + 1.year ]
  end

  def self.range(period, first)
    [ period.starts_on || Date.new(2000, 1, 1), period.last_day(first) ]
  end

  def self.overlap?(one, other, first)
    a = range(one, first)
    b = range(other, first)
    # With no first day on either, the one that ends sooner holds first and
    # the other from the day after it.
    return a[1] == b[1] if one.starts_on.nil? && other.starts_on.nil?

    a[0] <= b[1] && b[0] <= a[1]
  end

  # Strictly inside: the other starts before it and ends after it.
  def self.inside?(one, other, first)
    a = range(one, first)
    b = range(other, first)
    b[0] < a[0] && a[1] < b[1]
  end

  private_class_method :save_alone, :range, :overlap?, :inside?
end
