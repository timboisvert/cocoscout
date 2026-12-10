# frozen_string_literal: true

module Ticketing
  # One ticket type on one date, day by day: the price it sold at and how
  # far the date had sold, for the chart on Pricing rules. The price comes
  # from the log of changes (TicketPriceChangeJob); today's is read live,
  # so the last point agrees with "Right now".
  class PriceHistory
    MAX_DAYS = 366

    attr_reader :listing, :tier

    def initialize(listing, tier, range: nil, today: Time.zone.today)
      @listing = listing
      @tier = tier
      @range = range
      @today = today
    end

    # The days drawn: from the day the date was listed to today or the show,
    # within the chosen period.
    def days
      @days ||= begin
        first = listing.created_at.in_time_zone.to_date
        last = [ @today, listing.show.date_and_time.in_time_zone.to_date ].min
        if @range
          first = [ first, @range.begin.to_date ].max
          last = [ last, @range.end.to_date ].min
        end
        first > last ? [] : (first..last).to_a.last(MAX_DAYS)
      end
    end

    # { "YYYY-MM-DD" => dollars }
    def prices
      changes = TicketPriceChange.where(ticket_listing: listing, ticket_tier: tier).order(:created_at).to_a
      before = changes.first&.from_cents || tier.price_cents
      days.to_h do |day|
        cents = if day == @today
          TicketPricing.current_price_cents(listing, tier)
        else
          changes.select { |change| change.created_at.in_time_zone.to_date <= day }.last&.to_cents || before
        end
        [ day.iso8601, cents / 100.0 ]
      end
    end

    # { "YYYY-MM-DD" => percent of the date sold by the end of that day },
    # empty when the date has no limit to measure against.
    def sold
      capacity = listing.inventory.capacity
      return {} if capacity.nil? || capacity.zero?

      by_day = Ticket.where(ticket_listing_id: listing.id).sold.pluck(:created_at).group_by { |at| at.in_time_zone.to_date }.transform_values(&:size)
      days.to_h do |day|
        pct = day == @today ? TicketPriceRule.sold_pct(listing) : (100.0 * by_day.sum { |on, count| on <= day ? count : 0 } / capacity).floor
        [ day.iso8601, [ pct.to_i, 100 ].min ]
      end
    end
  end
end
