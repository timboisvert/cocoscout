# frozen_string_literal: true

require "csv"

# Ticketing → Donations (Tim, 2026-12-08): what was given in a period, by
# when it was paid. Four numbers, the donations a day for the shared chart,
# the list (refunded ones stay on it, marked), what each production
# brought in, and the list as a spreadsheet. Narrowed by a production (or
# the donation page, which has none) and by online or at the door.
class DonationsReport
  HOW = { "online" => %w[checkout page], "door" => %w[door_card door_tap door_cash], "recorded" => TicketDonation::RECORDED.keys }.freeze
  HOW_LABELS = { "online" => "Online", "door" => "While working the door", "recorded" => "Recorded by hand" }.freeze
  # The production choice for donations given on the donation page.
  PAGE = "page"
  HEADERS = [ "Date", "From", "Email", "For", "How", "Donated", "Fees covered", "You received", "Status", "Tax receipt sentence", "Order" ].freeze

  Summary = Data.define(:count, :given_cents, :received_cents, :card_count, :covered_count) do
    def average_cents = count.zero? ? 0 : (given_cents.to_f / count).round
    # Of the donations paid by card, how many covered the fees; nil with none.
    def covered_percent = card_count.zero? ? nil : (covered_count * 100.0 / card_count).round
  end

  attr_reader :organization, :period, :production_key, :how

  # A period key (the Donations page's choice), or, for Reports' Donations
  # report, the days from and to (both nil for all time).
  def initialize(organization, period: nil, production: nil, how: nil, from: nil, to: nil, days: false)
    @organization = organization
    @days = days
    @from = from
    @to = to
    @period = FinancialSummaryService::PERIODS.key?(period.to_s.to_sym) ? period.to_s.to_sym : :last_30_days
    @how = how.to_s.presence_in(HOW.keys)
    @production_key = production.to_s == PAGE ? PAGE : production.to_s.presence&.to_i
    @production_key = nil if @production_key.is_a?(Integer) && productions.none? { |p| p.id == @production_key }
  end

  def range
    return FinancialSummaryService::PERIODS.fetch(period).call unless @days
    return nil unless @from

    @from.beginning_of_day..@to.end_of_day
  end

  def all_time? = @days ? @from.nil? : period == :all_time

  # Has this organization ever been given anything? An empty page says how
  # to start; a quiet period says only that.
  def any_ever? = organization.ticket_donations.was_given.exists?

  # The productions donations have come in for, by name, for the choice.
  def productions
    @productions ||= organization.productions.where(id: organization.ticket_donations.was_given.select(:production_id)).order(:name).to_a
  end

  def page_donations? = organization.ticket_donations.was_given.where(production_id: nil).exists?

  # Every donation given in the period, as narrowed; a refunded one stays.
  def scope
    rows = organization.ticket_donations.was_given
    rows = rows.where(paid_at: range) if range
    rows = rows.where(channel: HOW.fetch(how)) if how
    case production_key
    when PAGE then rows.where(production_id: nil)
    when nil then rows
    else rows.where(production_id: production_key)
    end
  end

  # The list, newest first.
  def donations = scope.newest.includes(:production, :ticket_listing, :ticket_order)

  def summary
    @summary ||= begin
      kept = scope.given
      count, given, received = kept.pick(Arel.sql("COUNT(*)"), Arel.sql("COALESCE(SUM(total_cents), 0)"), Arel.sql("COALESCE(SUM(org_net_cents), 0)"))
      card = kept.where.not(channel: [ "door_cash" ] + TicketDonation::RECORDED.keys)
      Summary.new(count: count.to_i, given_cents: given.to_i, received_cents: received.to_i,
                  card_count: card.count, covered_count: card.where(fees_covered: true).count)
    end
  end

  # Donations given each day of the period (the last 90 days for longer ones).
  def daily
    from = [ range&.begin, 89.days.ago.beginning_of_day ].compact.max.to_date
    to = [ range&.end&.to_date, Date.current ].compact.min
    return {} if to < from

    counts = Hash.new(0)
    scope.given.where(paid_at: from.beginning_of_day..to.end_of_day).pluck(:paid_at).each { |at| counts[at.in_time_zone.to_date] += 1 }
    (from..to).to_h { |day| [ day.iso8601, counts[day] ] }
  end

  # What each production brought in, most first: [name, cents given, production or nil].
  def by_production
    recorded = TicketDonation::RECORDED.keys
    totals = scope.given.pluck(:production_id, :channel, :total_cents).each_with_object(Hash.new(0)) do |(id, channel, cents), sums|
      # With no production: given on the donation page or a campaign's, or recorded by hand.
      sums[id || (recorded.include?(channel) ? :recorded : :page)] += cents
    end
    names = organization.productions.where(id: totals.keys.grep(Integer)).index_by(&:id)
    totals.map { |id, cents| [ names[id]&.name || (id == :recorded ? "Recorded by hand" : "The donation page"), cents, names[id] ] }.sort_by { |name, cents, _| [ -cents, name ] }
  end

  def filename = "donations-#{period.to_s.dasherize}.csv"

  def to_csv
    money = ->(cents) { format("%.2f", cents / 100.0) }
    CSV.generate do |csv|
      csv << HEADERS
      donations.each do |donation|
        csv << [ donation.paid_at&.strftime("%Y-%m-%d"), donation.donor_name, donation.donor_email, donation.for_words, donation.how_words,
                 money.call(donation.total_cents), (donation.fees_covered? ? "Yes" : "No"), money.call(donation.org_net_cents),
                 (donation.status == "refunded" ? "Refunded" : "Given"), (donation.tax_receipt? ? "Yes" : "No"), donation.ticket_order&.code ]
      end
    end
  end
end
