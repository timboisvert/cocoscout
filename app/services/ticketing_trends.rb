# How an organization's ticket sales are trending, for the Sales card on
# Manage Ticketing (Tim, 2026-12-19: "a sliding window ... to get an idea of
# things are trending up or down"): the chart's views, how the next dates are
# selling against their production's past dates, and when tickets are
# purchased.
#
# Every number comes from one read of the organization's sales, kept in the
# cache until a sale, a change to an order, a refund, or a new day (Tim: "just
# cache it and then only update it when a ticket gets sold ... Or a new day").
# The read is one grouped query; everything here is worked out from it.
class TicketingTrends
  # The chart's views, in the order the switch lists them.
  VIEWS = {
    "daily" => "Each day",
    "rolling_7" => "Rolling 7 days",
    "rolling_14" => "Rolling 14 days",
    "rolling_30" => "Rolling 30 days",
    "weekly" => "Week by week",
    "months" => "This month and last",
    "pace" => "How the next dates are selling",
    "timing" => "When tickets are purchased"
  }.freeze
  # Views over time; the last two are drawn as lists in the same space.
  OVER_TIME = %w[daily rolling_7 rolling_14 rolling_30 weekly months].freeze
  DEFAULT_VIEW = "rolling_30"

  # Far enough back for Last Year and a rolling window before it.
  LOOKBACK = 760.days
  # A dated view always spans at least this much, however short the period.
  LEAST_DAYS = 60
  LEAST_WEEKS = 12
  # How many of a production's past dates "usual" is taken from.
  PAST_DATES = 8
  # The next dates looked at, and how far ahead.
  NEXT_DATES = 6
  NEXT_DAYS = 7

  # One group of tickets: when they were paid for, for which date, and how many.
  Sale = Data.define(:paid_at, :listing_id, :production_id, :show_at, :count)
  Chart = Data.define(:view, :data, :compare, :kind, :partial_from, :label, :compare_label, :headline)
  Pace = Data.define(:listing, :sold, :seats, :usual, :compared) do
    # Ahead, behind, or about usual; nil with too few past dates to say.
    def standing
      return nil unless compared
      return (sold.positive? ? :ahead : :usual) if usual.zero?

      gap = sold - usual
      return :usual if gap.abs < 2

      ratio = sold.to_f / usual
      ratio >= 1.15 ? :ahead : (ratio <= 0.85 ? :behind : :usual)
    end
  end
  Timing = Data.define(:total, :ahead, :weekdays, :busiest)

  def self.view_for(choice) = VIEWS.key?(choice.to_s) ? choice.to_s : DEFAULT_VIEW

  def initialize(organization, range: nil, today: Date.current, now: Time.current)
    @organization = organization
    @range = range
    @today = today
    @now = now
  end

  # The organization's sales, from the cache.
  def sales
    @sales ||= Rails.cache.fetch([ "ticketing-trends", 1, @organization.id, @today.iso8601, changed_at ], expires_in: 2.days) { read_sales }
                         .map { |row| Sale.new(paid_at: Time.zone.at(row[0]), listing_id: row[1], production_id: row[2], show_at: Time.zone.at(row[3]), count: row[4]) }
  end

  def chart(view)
    view = self.class.view_for(view)
    case view
    when "daily" then daily_chart
    when "weekly" then weekly_chart
    when "months" then months_chart
    else rolling_chart(view.delete_prefix("rolling_").to_i)
    end
  end

  # The next few dates in the coming week, each against what its
  # production's past dates had sold at the same time before curtain.
  def pace(listings_with_stats)
    listings_with_stats.map do |listing, stats|
      ahead = listing.show.date_and_time - @now
      past = past_dates(listing)
      usual = past.any? ? (past.sum { |show_at, rows| rows.sum { |sale| sale.paid_at <= show_at - ahead ? sale.count : 0 } }.to_f / past.size).round : 0
      Pace.new(listing: listing, sold: sold_for(listing.id), seats: stats.seats_to_sell, usual: usual, compared: past.size >= 2)
    end
  end

  # How far ahead, which weekday, and what time of day tickets were purchased
  # in the period.
  def timing
    rows = sales.select { |sale| in_range?(sale.paid_at) }
    total = rows.sum(&:count)
    ahead = Hash.new(0)
    weekdays = Array.new(7, 0)
    hours = Array.new(24, 0)
    rows.each do |sale|
      ahead[ahead_bucket(sale)] += sale.count
      weekdays[sale.paid_at.wday] += sale.count
      hours[sale.paid_at.hour] += sale.count
    end
    # The two hours together that sold the most, starting at the busier hour on a tie.
    busiest = (0..22).max_by { |hour| [ hours[hour] + hours[hour + 1], hours[hour] ] }
    Timing.new(total: total, ahead: AHEAD.keys.to_h { |key| [ key, ahead[key] ] }, weekdays: weekdays,
               busiest: total.positive? ? busiest : nil)
  end

  AHEAD = { day_of: "Day of the show", one: "1 day before", few: "2 to 3 days before", week: "4 to 7 days before",
            two_weeks: "8 to 14 days before", more: "15 days or more" }.freeze

  private

  # What makes the cached read out of date: any change to an order, and any refund.
  def changed_at
    orders = @organization.ticket_orders.maximum(:updated_at)
    refunds = TicketRefund.where(organization_id: @organization.id).maximum(:updated_at)
    [ orders, refunds ].compact.max&.to_f
  end

  def read_sales
    Ticket.joins(:ticket_order, ticket_listing: :show)
          .where(ticket_orders: { organization_id: @organization.id, status: TicketingDashboard::SOLD_STATUSES }, status: Ticket::SOLD_STATUSES)
          .where.not(ticket_orders: { channel: "comp" })
          .where(ticket_orders: { paid_at: (@today - LOOKBACK).beginning_of_day.. })
          .group("ticket_orders.paid_at", "tickets.ticket_listing_id", "ticket_listings.production_id", "shows.date_and_time")
          .count
          .map { |(paid_at, listing_id, production_id, show_at), count| [ paid_at.to_f, listing_id, production_id, show_at.to_f, count ] }
  end

  def per_day
    @per_day ||= sales.each_with_object(Hash.new(0)) { |sale, days| days[sale.paid_at.to_date] += sale.count }
  end

  def first_sale = per_day.keys.min

  def in_range?(time) = @range.nil? ? true : @range.cover?(time)

  # The days a dated view spans: the period, up to today, at least LEAST_DAYS
  # back from its end, and never more than a year.
  def span(least)
    to = [ @range&.end&.to_date, @today ].compact.min
    from = @range&.begin&.to_date || first_sale || to
    from = [ from, to - least + 1 ].min
    from = [ from, to - 365 ].max
    from..to
  end

  def daily_chart
    from = [ @range&.begin&.to_date, @today - 89 ].compact.max
    to = [ @range&.end&.to_date, @today ].compact.min
    data = to < from ? {} : (from..to).to_h { |day| [ day.iso8601, per_day[day] ] }
    Chart.new(view: "daily", data: data, compare: nil, kind: "line", partial_from: nil, label: "tickets", compare_label: nil, headline: nil)
  end

  def rolling_chart(window)
    days = span(LEAST_DAYS)
    # Nothing before the first sale: a line of zeros says nothing.
    start = first_sale ? [ days.begin, first_sale ].max : days.begin
    total = ->(day) { (0...window).sum { |back| per_day[day - back] } }
    data = start > days.end ? {} : (start..days.end).to_h { |day| [ day.iso8601, total.call(day) ] }
    now = total.call(days.end)
    before = total.call(days.end - window)
    headline = "#{ActiveSupport::NumberHelper.number_to_delimited(now)} sold in the #{window} days to #{day_words(days.end)}"
    headline += first_sale && first_sale <= days.end - (2 * window) + 1 ? ", #{change_words(now, before)} the #{window} days before" : ""
    Chart.new(view: "rolling_#{window}", data: data, compare: nil, kind: "line", partial_from: nil,
              label: "tickets in #{window} days", compare_label: nil, headline: headline)
  end

  def weekly_chart
    days = span(LEAST_WEEKS * 7)
    data = {}
    # From the week of the first sale: empty weeks before it say nothing.
    from = [ days.begin, first_sale || days.begin ].max.beginning_of_week
    (from..days.end).step(7) do |monday|
      data[monday.iso8601] = (monday..[ monday + 6, days.end ].min).sum { |day| per_day[day] }
    end
    this_week = days.end.beginning_of_week
    # A week that holds today is not over, even on its last day.
    unfinished = days.end == @today || days.end < this_week + 6
    headline = if unfinished
      "#{data[this_week.iso8601].to_i} sold so far this week. The week before had #{data[(this_week - 7).iso8601].to_i}."
    else
      "#{data[this_week.iso8601].to_i} sold in the week of #{this_week.strftime('%B %-d')}."
    end
    Chart.new(view: "weekly", data: data, compare: nil, kind: "bar", partial_from: (this_week.iso8601 if unfinished),
              label: "tickets that week", compare_label: nil, headline: headline)
  end

  # This month's running total against last month's, day by day.
  def months_chart
    month = @today.beginning_of_month
    last = month.prev_month
    running = ->(start, upto) { sum = 0; (start..upto).map { |day| sum += per_day[day] } }
    now = running.call(month, @today)
    before = running.call(last, last.end_of_month)
    data = (month..month.end_of_month).each_with_index.to_h { |day, i| [ day.iso8601, now[i] ] }
    compare = (month..month.end_of_month).each_with_index.to_h { |day, i| [ day.iso8601, before[i] ] }
    same_day = before[[ @today.day, before.size ].min - 1].to_i
    headline = "#{now.last} sold by #{@today.strftime('%B %-d')}. #{last.strftime('%B')} had #{same_day} by the #{@today.day.ordinalize}, and #{before.last} in all."
    Chart.new(view: "months", data: data, compare: compare, kind: "line", partial_from: nil,
              label: month.strftime("%B"), compare_label: last.strftime("%B"), headline: headline)
  end

  def sold_for(listing_id) = sales.sum { |sale| sale.listing_id == listing_id ? sale.count : 0 }

  # The production's last few dates that have played and sold here.
  def past_dates(listing)
    @by_production ||= sales.group_by(&:production_id)
    rows = (@by_production[listing.production_id] || []).select { |sale| sale.show_at < @now }
    rows.group_by(&:listing_id).values.map { |dated| [ dated.first.show_at, dated ] }.sort_by(&:first).last(PAST_DATES)
  end

  def ahead_bucket(sale)
    days = (sale.show_at.to_date - sale.paid_at.to_date).to_i
    case days
    when ..0 then :day_of
    when 1 then :one
    when 2..3 then :few
    when 4..7 then :week
    when 8..14 then :two_weeks
    else :more
    end
  end

  def day_words(day) = day == @today ? "today" : day.strftime("%B %-d")

  def change_words(now, before)
    return "up from none in" if before.zero? && now.positive?
    return "the same as" if before == now || before.zero?

    percent = ((now - before) * 100.0 / before).round
    "#{percent.positive? ? 'up' : 'down'} #{percent.abs}% from #{ActiveSupport::NumberHelper.number_to_delimited(before)} in"
  end
end
