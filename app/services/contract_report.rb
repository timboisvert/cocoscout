# frozen_string_literal: true

# Contract reports (Manage::ContractReportsController): the money of every
# live contract (active or completed, never a draft or a cancelled one) over
# a period, by day, week, or month, by contract, or by contractor; and its
# dates by room.
#
# Money is Contract#money_summary for the period, the same numbers the
# Money hub folds in: a show's money on the day of the show, a payment's on
# the day it's for, and only once that day has come or it's paid. So a
# period that runs past today counts nothing ahead of today. Dates are
# ContractDates: each booked night, upcoming ones too.
class ContractReport
  GRAINS = %w[day week month].freeze

  Row = Data.define(:key, :from, :to, :contracts, :dates, :money_in, :money_out) do
    def keep = (money_in - money_out).round(2)
    def any? = dates.positive? || money_in.nonzero? || money_out.nonzero?
  end

  # A contractor's contracts, under the name they go by.
  Contractor = Data.define(:name, :contracts)

  def initialize(organization, from: nil, to: nil)
    @organization = organization
    @from = from
    @to = to
  end

  def contracts
    @contracts ||= Contract.preload_money_data(
      @organization.contracts.where(status: %w[active completed]).includes(:production).to_a
    )
  end

  # Every contract's dates inside the period, upcoming ones too.
  def dates
    @dates ||= ContractDates.for(contracts).transform_values do |entries|
      entries.select { |entry| in_period?(entry.date) }
    end
  end

  def summary
    row(:total, contracts)
  end

  # A row per contract with a date or money in the period, the most kept first.
  def by_contract
    contracts.map { |contract| row(contract, [ contract ]) }.select(&:any?).sort_by { |r| [ -r.keep, label(r.key) ] }
  end

  # A row per contractor (by the name on their contracts) with a date or
  # money in the period, the most kept first.
  def by_contractor
    contracts.group_by { |contract| contract.contractor_name.to_s.strip.downcase }.map do |_, mine|
      row(Contractor.new(name: mine.first.contractor_name.to_s.strip.presence || "No contractor named", contracts: mine), mine)
    end.select(&:any?).sort_by { |r| [ -r.keep, r.key.name.downcase ] }
  end

  # A row per day, week, or month of the period, in order, the empty ones too
  # (a chart draws them as zero). A week is a calendar week, cut to the period.
  def by_date(grain = "day")
    grain = GRAINS.include?(grain) ? grain : "day"
    by_day = activity_by_day
    buckets(grain).map do |start, finish|
      active = (start..finish).flat_map { |day| by_day[day] || [] }.uniq
      row(start, active, from: start, to: finish)
    end
  end

  # A row per room, with its dates by kind of event and the contracts that
  # booked it, the busiest first. A date with no room is "No room".
  def by_room
    entries = contracts.flat_map { |contract| dates[contract.id].to_a.map { |entry| [ contract, entry ] } }
    entries.group_by { |_, entry| entry.room.presence || "No room" }.map do |room, booked|
      { room: room, dates: booked.size, contracts: booked.map(&:first).uniq.size,
        by_type: booked.group_by { |_, entry| entry.event_type.to_s }.transform_values(&:size) }
    end.sort_by { |r| [ -r[:dates], r[:room].downcase ] }
  end

  # The kinds of event among the period's dates, shows first.
  def event_types
    types = dates.values.flatten.map { |entry| entry.event_type.to_s }.uniq
    types.sort_by { |type| [ ContractDates::DOT_CLASSES.keys.index(type) || 99, type ] }
  end

  # A contract's name in a row: its production, then who it's with.
  def label(contract)
    production = contract.production_name.presence || contract.production&.name
    contractor = contract.contractor_name.to_s.strip
    return contractor.presence || "Contract" if production.blank?
    return production if contractor.blank? || production.strip.casecmp?(contractor)

    "#{production} (#{contractor})"
  end

  private

  def row(key, mine, from: @from, to: @to)
    money = mine.map { |contract| contract.money_summary(range(from, to)) }
    Row.new(key: key, from: from, to: to, contracts: mine.size,
            dates: mine.sum { |contract| dates[contract.id].to_a.count { |entry| entry.date.between?(from || entry.date, to || entry.date) } },
            money_in: money.sum { |m| m[:money_in].to_f }.round(2),
            money_out: money.sum { |m| m[:money_out].to_f }.round(2))
  end

  # The period as times, for money_summary; all time is everything up to now.
  def range(from, to)
    zone = Time.zone
    start = from ? zone.local(from.year, from.month, from.day) : zone.local(2000, 1, 1)
    finish = to ? zone.local(to.year, to.month, to.day).end_of_day : Time.current.end_of_day
    start..finish
  end

  def in_period?(day)
    (@from.nil? || day >= @from) && (@to.nil? || day <= @to)
  end

  # The contracts with something on each day: a date, a show's money, or a
  # payment for that day. Only those are summed for a day, week, or month.
  def activity_by_day
    by_day = Hash.new { |h, k| h[k] = [] }
    contracts.each do |contract|
      days = dates[contract.id].to_a.map(&:date)
      days += contract.money_shows.map { |show| show.date_and_time.to_date }
      days += contract.live_contract_payments.filter_map { |payment| payment.due_date || payment.paid_date }
      days.uniq.each { |day| by_day[day] << contract if in_period?(day) }
    end
    by_day
  end

  # The period's days; with no period, from the first day anything happened
  # to today.
  def buckets(grain)
    first = @from || activity_by_day.keys.min
    last = @to || Date.current
    return [] if first.nil? || first > last

    list = []
    start = first
    while start <= last
      finish = case grain
      when "month" then start.end_of_month
      when "week" then start.end_of_week
      else start
      end
      list << [ start, [ finish, last ].min ]
      start = finish + 1
    end
    list
  end
end
