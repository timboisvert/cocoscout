# frozen_string_literal: true

module Manage
  # Ticketing's home: how sales are going, what needs the theater, and every
  # upcoming show a click away (TicketingDashboard).
  class TicketingController < Manage::TicketingBaseController
    def index
      @dashboard = TicketingDashboard.new(Current.organization, period: params[:period].presence || :last_30_days)
      @balance = CocoScoutBalance.summary(Current.organization)
      # The dates list: upcoming (a production with its next dates), or past (each date, newest first).
      @dates = params[:dates] == "past" ? "past" : "upcoming"
      @trends = TicketingTrends.new(Current.organization, range: @dashboard.range)
      @chart_view = chosen_chart_view
      # Only the view chosen is worked out.
      case @chart_view
      when "pace" then @pace = @trends.pace(next_dates)
      when "timing" then @timing = @trends.timing
      else @chart = @trends.chart(@chart_view)
      end
    end

    private

    # The Sales chart's view: the one chosen now, else the one this person
    # chose last, on any device.
    def chosen_chart_view
      chosen = params[:chart].presence
      return TicketingTrends.view_for(Current.user.page_choices["ticketing_chart"]) unless chosen

      view = TicketingTrends.view_for(chosen)
      Current.user.update_column(:page_choices, Current.user.page_choices.merge("ticketing_chart" => view)) unless Current.user.page_choices["ticketing_chart"] == view
      view
    end

    # The dates in the coming week, soonest first, with their seat counts.
    def next_dates
      listings = Ticketing::ComingUp.new(Current.organization).upcoming
                                    .where(shows: { date_and_time: Time.current..TicketingTrends::NEXT_DAYS.days.from_now })
                                    .includes(:production, :show).order("shows.date_and_time", :id)
                                    .limit(TicketingTrends::NEXT_DATES).to_a
      stats = Ticketing::ListingStats.for(listings)
      listings.map { |listing| [ listing, stats.fetch(listing.id) ] }
    end
  end
end
