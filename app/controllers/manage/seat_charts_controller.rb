# frozen_string_literal: true

module Manage
  # Seat charts (advanced ticketing plan §1; seat charts plan, Part 1):
  # drawn for one room from Ticketing → Settings → Rooms and seating, in the
  # designer. A chart is the room and nothing else: sections (rows of seats,
  # tables, a standing area) and labels that sell nothing (the stage, the
  # bar). Prices and which production sells on it are chosen elsewhere.
  #
  # The designer (app/javascript/seat_designer) keeps the chart in the
  # browser as one document and saves it whole (Ticketing::ChartDocument).
  class SeatChartsController < Manage::TicketingBaseController
    before_action :set_chart, except: %i[new create]
    before_action :set_for_production

    def new
      @room = org_rooms.find(params[:room_id])
      @chart = SeatChart.new(location_space: @room, name: "#{@room.known_as} seating")
      @to_copy = room_charts
    end

    def create
      @room = org_rooms.find(params.dig(:seat_chart, :location_space_id))
      name = params.dig(:seat_chart, :name).to_s.squish.presence || "#{@room.known_as} seating"
      # It starts as an empty room, or as a copy of another of the room's charts.
      if (source = room_charts.find_by(id: params[:copy_of].presence))
        @chart = Ticketing::ChartDocument.copy!(source, name: name.first(80))
        return redirect_to(design_path)
      end

      @chart = Current.organization.seat_charts.new(location_space: @room, name: name)
      if @chart.save
        redirect_to design_path
      else
        @to_copy = room_charts
        render :new, status: :unprocessable_entity
      end
    end

    # Another chart of the same room that starts as this one is: the same
    # room set up another way. The copy opens in the designer.
    def copy
      twin = Ticketing::ChartDocument.copy!(@chart, name: @chart.copy_name)
      redirect_to manage_design_seat_chart_path(twin, production_id: @for_production&.id), notice: "This is a copy of #{@chart.name}. Changes here leave #{@chart.name} as it is."
    end

    # A chart's page is its designer (Tim, 2026-12-11).
    def show
      flash.keep
      redirect_to design_path
    end

    def design
      @document = Ticketing::ChartDocument.for(@chart)
      render layout: "designer"
    end

    def save_document
      body = JSON.parse(request.raw_post)
      Ticketing::ChartDocument.apply!(@chart, body.is_a?(Hash) ? body["document"] : nil)
      render json: { document: Ticketing::ChartDocument.for(@chart) }
    rescue Ticketing::ChartDocument::Stale => e
      render json: { error: e.message, stale: true }, status: :conflict
    rescue Ticketing::ChartDocument::Invalid, JSON::ParserError => e
      words = e.is_a?(Ticketing::ChartDocument::Invalid) ? e.message : "The chart did not arrive whole. Reload the page and try again."
      render json: { error: words, document: Ticketing::ChartDocument.for(@chart.reload) }, status: :unprocessable_content
    end

    # Archived: nothing new can choose it, and dates already on it keep
    # selling. Active again: it can be chosen.
    # A room that sells seats on this chart keeps it until the room is
    # given another default chart; archiving any other default chart hands
    # the default on to the room's next chart.
    def change_status
      to = params[:status].to_s
      return redirect_to(back_path, alert: "That can't be done.") unless to.in?(SeatChart::STATUSES)
      return redirect_to(back_path, alert: room_sells_on_it) if to == "archived" && @chart.room_sells_on_it?
      return redirect_to(back_path, alert: productions_sell_on_it) if to == "archived" && @chart.productions_on_the_default.any?

      @chart.update!(status: to)
      RoomTicketingSetting.find_by(location_space_id: @chart.location_space_id)&.pass_default_on!(@chart) if @chart.archived?
      redirect_to back_path, notice: (from_rooms? ? "#{@chart.name} is #{@chart.archived? ? 'archived' : 'back with the room\'s charts'}." : nil)
    end

    def destroy
      return redirect_to(design_path, alert: productions_sell_on_it) if @chart.productions_on_the_default.any?
      return redirect_to(design_path, alert: "This chart is in use; archive it instead.") if @chart.in_use?
      return redirect_to(design_path, alert: room_sells_on_it) if @chart.room_sells_on_it?

      @chart.destroy!
      redirect_to manage_ticketing_settings_path(section: "rooms"), notice: "#{@chart.name} is deleted."
    end

    private

    def set_chart
      @chart = Current.organization.seat_charts.includes(:location_space).find(params[:id])
    end

    # The production the chart was opened from, carried along so the
    # designer can lead back to its seating.
    def set_for_production
      @for_production = params[:production_id].present? ? Current.organization.productions.find_by(id: params[:production_id]) : nil
    end

    def design_path = manage_design_seat_chart_path(@chart, production_id: @for_production&.id)

    # Archived or brought back from the room's list of charts, it goes back
    # to the list; from the designer, to the designer.
    def from_rooms? = params[:from] == "rooms"
    def back_path = from_rooms? ? manage_ticketing_settings_section_path(section: "rooms") : design_path

    def room_sells_on_it
      room = @chart.location_space.known_as
      "#{room} sells seats on #{@chart.name}. Make another chart #{room}'s default chart, or change #{room} to general admission, first."
    end

    def productions_sell_on_it
      room = @chart.location_space.known_as
      names = @chart.productions_on_the_default.map(&:name).sort
      "#{names.to_sentence} #{names.one? ? 'sells' : 'sell'} seats on #{@chart.name}, as #{room}'s default chart. Make another chart #{room}'s default chart, or change #{names.one? ? 'its' : 'their'} seating, first."
    end

    # The room's charts a new one can start as a copy of.
    def room_charts = Current.organization.seat_charts.usable.where(location_space_id: @room.id).order(:name)

    def org_rooms
      LocationSpace.joins(:location).where(locations: { organization_id: Current.organization.id })
    end
  end
end
