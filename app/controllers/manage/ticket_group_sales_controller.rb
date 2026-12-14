# frozen_string_literal: true

module Manage
  # Group sales (Tim, 2026-12-09: "Group sales is what I would call the
  # other one"): every group in one place, under "Seasons, memberships, and
  # groups". The board has a column for where each group's money stands
  # (seats held, invoice sent, paid); the list has every group, the ones
  # whose seats were let go included. A group's own page is on its date
  # (Manage::TicketGroupBookingsController).
  class TicketGroupSalesController < Manage::TicketingBaseController
    VIEWS = { "board" => "Board", "list" => "List" }.freeze
    DATES = { "upcoming" => "Upcoming dates", "all" => "Every date" }.freeze
    STAGES = { held: [ "Seats held", "No invoice sent yet" ], invoiced: [ "Invoice sent", "Waiting for payment" ], paid: [ "Paid", "Tickets issued" ] }.freeze
    # A column shows this many; the rest are in the list.
    SHOWN = 8

    def index
      @view = params[:view].presence_in(VIEWS.keys) || "board"
      @dates = params[:dates].presence_in(DATES.keys) || "upcoming"
      mine = TicketGroupBooking.where(organization: Current.organization).joins(ticket_listing: :show)
      @productions = Current.organization.productions.where(id: mine.select("shows.production_id")).order(:name).to_a
      @production = @productions.find { |production| production.id.to_s == params[:production].to_s }
      @listing = Current.organization.ticket_listings.includes(:production, :show).find_by(id: params[:date]) if params[:date].present?

      scope = mine.includes(:invoice, :ticket_tier, :ticket_order, ticket_listing: [ :production, :show ])
      scope = scope.where(shows: { production_id: @production.id }) if @production
      scope = scope.where(ticket_listing_id: @listing.id) if @listing
      scope = scope.where(shows: { date_and_time: Time.current.beginning_of_day.. }) if @dates == "upcoming" && !@listing
      @bookings = scope.order("shows.date_and_time", :created_at).to_a
      @live = @bookings.select(&:live?)
      @by_stage = @live.group_by(&:stage)
      @held_seats = @live.select(&:booked?).sum(&:seats)
      @owed_cents = @live.sum(&:owed_cents)
    end

    # Hold seats for a group, in its window: the production first, then
    # its date (Tim, 2026-12-13: a list of every date "is not
    # sustainable"). The window loads this when it opens and each step
    # loads in its place; an organization with one production goes
    # straight to its dates. The dates are the ones that can still sell.
    def choose_date
      # Only ever inside the window; the address on its own goes to the page.
      return redirect_to(manage_ticket_group_sales_path) unless turbo_frame_request?

      listings = Current.organization.ticket_listings.joins(:show).includes(:show, production: { wide_image_attachment: :blob })
                        .where.not(status: %w[canceled closed]).where(shows: { canceled: false })
                        .where("shows.date_and_time > ?", Time.current).order("shows.date_and_time").to_a
      # Soonest next date first, as Ticketing's productions are.
      @by_production = listings.select(&:production).group_by(&:production)
      @production = @by_production.keys.find { |production| production.id.to_s == params[:production_id].to_s }
      @production ||= @by_production.keys.first if @by_production.one?
      @dates = @production ? @by_production[@production] : []
      render layout: false
    end
  end
end
