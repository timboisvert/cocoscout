# frozen_string_literal: true

module Ticketing
  # What a season's page shows (Tim, 2026-12-09): the four numbers, the grid
  # of productions by series with each cell's date, who subscribes to each
  # series, and its prices by zone.
  class SeasonPage
    attr_reader :pass

    def initialize(pass)
      @pass = pass
    end

    def series = @series ||= pass.series.includes(pass_shows: { ticket_listing: :show }).to_a
    def productions = @productions ||= pass.season_productions

    # This season's subscribers, whatever became of them at renewal.
    def subscribers = @subscribers ||= pass.subscriptions.where(status: %w[active renewal_open renewed released]).includes(:series).order(:buyer_name).to_a
    def subscriber_count = subscribers.size
    def renewed_count = subscribers.count(&:renewed_from_id)
    def seat_count = subscribers.sum(&:quantity)
    def choosers = subscribers.select(&:chooses_dates?)

    # Money subscribers paid: their tickets on each date, and the credits of
    # those who choose their dates.
    def sales_cents
      pass.tickets.where(status: Ticket::SOLD_STATUSES).sum("tickets.price_cents - tickets.discount_cents") +
        pass.holdings.where(status: %w[active ended]).sum(:price_cents)
    end

    # Last season's subscribers invited to this one who have not renewed.
    def waiting_to_renew = @waiting_to_renew ||= pass.renews_from ? Subscriptions.invited(pass).where(status: "renewal_open").count : 0
    def to_invite = pass.renews_from ? pass.renews_from.subscriptions.where(status: "active").count : 0

    # [ series, production ] => the date in that cell.
    def cells
      @cells ||= series.flat_map { |one| one.pass_shows.map { |row| [ [ one.id, row.ticket_listing.production_id ], row ] } }.to_h
    end

    # A production's dates that can go in a cell: still to play, not
    # canceled, plus whatever is in the cell now.
    def dates_for(production)
      @dates ||= pass.organization.ticket_listings.joins(:show).includes(:show)
                     .where(production_id: productions.map(&:id), shows: { canceled: false }).where.not(status: "canceled")
                     .where("shows.date_and_time > ?", Time.current).order("shows.date_and_time").to_a.group_by(&:production_id)
      @dates[production.id].to_a
    end

    # Productions with ticketing that are not in the season yet.
    def productions_to_add
      pass.organization.productions.where(id: pass.organization.ticket_listings.select(:production_id))
          .where.not(id: productions.map(&:id)).order(:name).to_a
    end

    # series id => [ subscribers, seats ].
    def by_series
      @by_series ||= subscribers.reject(&:chooses_dates?).group_by(&:ticket_pass_series_id).transform_values { |list| [ list.size, list.sum(&:quantity) ] }
    end

    def zones = @zones ||= pass.zone_names
    def problems = @problems ||= pass.season_problems
    def previous_seasons = pass.organization.ticket_passes.where(kind: "subscription").where.not(id: pass.id).order(created_at: :desc).to_a
  end
end
