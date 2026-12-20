# frozen_string_literal: true

# An organization's course sales for a period (Courses → Course sales, and
# Reports on Pro): the totals, then the same money by date, by course, and
# inside one course by run and by named price. A registration counts on the
# day it was paid for, in the organization's time zone.
#
# The numbers mean what they mean on a course's own page (Courses::OfferingStats):
#   registrations — people registered at the end (a refunded one drops out)
#   sales_cents   — the course's price, before tax and fees
#   tax_cents     — sales tax collected, in its own column, never in "You keep"
#   fee_cents     — our fee and card processing that came out of the price;
#                   what students paid on top is not counted
#   refunded_cents — what went back to students
#   keep_cents    — sales less the fees that came out of them
class CourseSalesReport
  GRAINS = %w[day week month].freeze

  Row = Data.define(:key, :from, :to, :registrations, :sales_cents, :tax_cents, :fee_cents, :refunded_cents, :keep_cents) do
    def any? = registrations.positive? || refunded_cents.positive?
  end

  attr_reader :from, :to

  # from and to are days, or both nil for every sale there has been.
  # production_ids: only these courses; nil means every course of the organization.
  def initialize(organization, from: nil, to: nil, production_ids: nil)
    @organization = organization
    @from = from
    @to = to
    @production_ids = production_ids
  end

  def summary
    @summary ||= row(nil, registrations)
  end

  # A row per day, week, or month of the period, in order, the empty ones too
  # (a chart draws them as zero). A week is a calendar week (Sunday to
  # Saturday), cut to the period's days.
  def by_date(grain = "day")
    grain = GRAINS.include?(grain) ? grain : "day"
    by_start = registrations.group_by { |registration| bucket_start(sold_on(registration), grain) }
    buckets(grain).map { |start, finish| row(start, by_start.fetch(start, []), from: start, to: finish) }
  end

  # A row per course with a sale in the period, most sales first.
  def by_course
    registrations.group_by { |registration| registration.course_offering.production }
                 .map { |production, rows| row(production, rows) }
                 .sort_by { |r| [ -r.sales_cents, r.key.name.to_s ] }
  end

  # A row per run of one course, the latest run first, the ones with nothing
  # sold in the period too.
  def by_run(production)
    sold = registrations.group_by(&:course_offering_id)
    production.course_offerings.order(created_at: :desc, id: :desc).map { |run| row(run, sold.fetch(run.id, [])) }
  end

  # A row per named price of one course ("Early bird"), with the regular
  # price and people added by hand as their own rows.
  # What Pay what you can students of a course chose: the least, the most,
  # and the middle amount, or nil when nobody has paid that way.
  def pwyc_spread(production)
    run_ids = production.course_offerings.pluck(:id).to_set
    paid = registrations.select { |r| run_ids.include?(r.course_offering_id) && r.confirmed? && r.pay_what_you_can? && r.channel != "manual" }
                        .map { |r| r.amount_cents.to_i }.sort
    return nil if paid.empty?

    middle = paid.size / 2
    { least_cents: paid.first, most_cents: paid.last, median_cents: paid.size.odd? ? paid[middle] : ((paid[middle - 1] + paid[middle]) / 2.0).round }
  end

  def by_price(production)
    run_ids = production.course_offerings.pluck(:id).to_set
    registrations.select { |registration| run_ids.include?(registration.course_offering_id) }
                 .group_by { |registration| price_label(registration) }
                 .map { |label, rows| row(label, rows) }
                 .sort_by { |r| [ -r.registrations, r.key ] }
  end

  def self.zone(organization) = CoursePrices.zone(organization)

  private

  # Every registration paid for (or added by hand) in the period, refunded
  # ones included, so their refunds show.
  def registrations
    @registrations ||= begin
      scope = CourseRegistration.where(status: %w[confirmed refunded])
                                .joins(course_offering: :production).where(productions: { organization_id: @organization.id })
                                .includes(course_offering: :production)
      scope = scope.where(course_offerings: { production_id: @production_ids }) if @production_ids
      if @from && @to
        zone = self.class.zone(@organization)
        sold = "COALESCE(course_registrations.paid_at, course_registrations.registered_at)"
        scope = scope.where("#{sold} >= ? AND #{sold} < ?", zone.local(@from.year, @from.month, @from.day), zone.local(@to.year, @to.month, @to.day) + 1.day)
      end
      scope.to_a
    end
  end

  def sold_on(registration)
    (registration.paid_at || registration.registered_at).in_time_zone(self.class.zone(@organization)).to_date
  end

  def price_label(registration)
    return "Added by hand" if registration.channel == "manual"
    return TicketTier::PWYC_NAME if registration.pay_what_you_can?

    registration.price_name.presence || "Regular price"
  end

  def row(key, rows, from: nil, to: nil)
    kept = rows.select(&:confirmed?)
    back = rows.select(&:refunded?)
    Row.new(key: key, from: from, to: to, registrations: kept.size,
            sales_cents: kept.sum { |r| r.amount_cents.to_i }, tax_cents: kept.sum { |r| r.tax_cents.to_i },
            fee_cents: kept.sum { |r| r.cocoscout_fee_cents.to_i },
            refunded_cents: back.sum { |r| r.refunded_cents || (r.amount_cents.to_i + r.tax_cents.to_i) },
            keep_cents: kept.sum { |r| r.amount_cents.to_i - r.cocoscout_fee_cents.to_i })
  end

  def bucket_start(day, grain)
    case grain
    when "month" then [ day.beginning_of_month, first_day ].max
    when "week" then [ day.beginning_of_week, first_day ].max
    else day
    end
  end

  # The period's days; with no period, from the first sale to the last.
  def first_day = @from || registrations.map { |r| sold_on(r) }.min
  def last_day = @to || registrations.map { |r| sold_on(r) }.max

  def buckets(grain)
    return [] if first_day.nil?

    list = []
    start = first_day
    while start <= last_day
      finish = case grain
      when "month" then start.end_of_month
      when "week" then start.end_of_week
      else start
      end
      list << [ start, [ finish, last_day ].min ]
      start = finish + 1
    end
    list
  end
end
