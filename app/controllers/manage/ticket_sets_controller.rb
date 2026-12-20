# frozen_string_literal: true

module Manage
  # Ticket sets (Tim, 2026-12-08): the ticket types an organization sells the
  # same way again and again, saved under a name, from Ticketing → Settings →
  # Ticket sets. A set is made here, or from a production's own ticket types
  # ("Save as a ticket set"). A production's Tickets tab and a contract's
  # Tickets step start from one; nothing is ever linked back to the set.
  # A set for a seat chart also has the rows each ticket type covers on it,
  # chosen on the set's own page, and one of a chart's sets is its default.
  class TicketSetsController < Manage::TicketingBaseController
    before_action :set_ticket_set, only: %i[edit update destroy copy make_default]

    def new
      chart = org_charts.find_by(id: params[:chart_id])
      @ticket_set = Current.organization.ticket_sets.new(seat_chart: chart, location_space: chart&.location_space || org_rooms.find_by(id: params[:room_id]))
    end

    # From the form, or (from_production_id) a production's ticket types as they are.
    def create
      return create_from_production if params[:from_production_id].present?

      @ticket_set = Current.organization.ticket_sets.new
      if save_set
        # A set for a chart goes on to its own page, where its rows are chosen.
        if @ticket_set.seat_chart
          redirect_to manage_ticket_set_path(@ticket_set), notice: "#{@ticket_set.name} is saved. Now choose the rows each ticket type covers on #{@ticket_set.seat_chart.name}."
        else
          redirect_to sets_path, notice: "#{@ticket_set.name} is saved. New productions and contracts can start from it."
        end
      else
        render :new, status: :unprocessable_content
      end
    end

    def edit
      @started = @ticket_set.production_ticketings.includes(:production, ticket_tiers: :bundle_of).to_a.sort_by { |setup| setup.production.name.downcase }
    end

    def update
      if save_set
        redirect_to manage_ticket_set_path(@ticket_set), notice: "Saved. Productions that started from this set keep what they have."
      else
        @started = []
        render :edit, status: :unprocessable_content
      end
    end

    def destroy
      name = @ticket_set.name
      @ticket_set.destroy!
      redirect_to sets_path, notice: "#{name} is removed. Productions that started from it keep their ticket types."
    end

    def copy
      copy = @ticket_set.copy!(free_name("Copy of #{@ticket_set.name}"))
      redirect_to manage_ticket_set_path(copy), notice: "This is a copy of #{@ticket_set.name}. Give it its own name and change what differs."
    end

    # "Make this the default": the chart's default ticket set, offered first
    # to a production that sells on the chart.
    def make_default
      chart = @ticket_set.seat_chart
      unless chart && @ticket_set.painted?
        return redirect_back(fallback_location: sets_path, alert: "A default ticket set is for a seat chart, with the rows each ticket type covers chosen.")
      end

      chart.update!(default_ticket_set: @ticket_set)
      redirect_back fallback_location: sets_path, notice: "#{@ticket_set.name} is #{helpers.possessive(chart.name)} default ticket set. A production that sells seats on #{chart.name} is offered it first."
    end

    private

    def create_from_production
      production = Current.organization.productions.find(params[:from_production_id])
      setup = production.production_ticketing
      if setup.nil? || setup.ticket_tiers.active.none?
        return redirect_back(fallback_location: sets_path, alert: "#{production.name} has no ticket types to save yet.")
      end
      if TicketSet.pay_what_you_can?(setup)
        return redirect_back(fallback_location: sets_path, alert: "#{production.name} is priced Pay what you can, and a ticket set holds fixed-price ticket types.")
      end

      name = params[:name].to_s.squish.presence || production.name
      taken = name != free_name(name)
      # Named by hand (the production's own window) a taken name is said; left to us, it gets a number.
      if taken && params[:name].present?
        return redirect_back(fallback_location: sets_path, alert: "You already have a ticket set called #{name}. Give this one another name.")
      end

      room = params[:for_room] == "1" ? TicketSet.room_for(production) : nil
      set = TicketSet.from_setup!(setup, name: free_name(name), room: room)
      if %w[production seating].include?(params[:back])
        redirect_to manage_edit_production_ticketing_path(production, section: params[:back] == "seating" ? "seating" : "tickets"),
                    notice: "Saved as the ticket set #{set.name}#{" for #{set.seat_chart.name}" if set.seat_chart}. #{production.name} did not change."
      else
        redirect_to manage_ticket_set_path(set), notice: "#{helpers.possessive(production.name)} ticket types are saved as a set. Give it the name you want."
      end
    end

    def save_set
      raw = params.require(:ticket_set)
      attrs = { name: raw[:name], location_space: org_rooms.find_by(id: raw[:location_space_id].presence) }
      # General admission, or seats on one chart (the set keeps the chart it has).
      attrs[:seat_chart] = org_charts.or(SeatChart.where(id: @ticket_set.seat_chart_id)).find_by(id: raw[:seat_chart_id].presence) if raw.key?(:seat_chart_id)
      rows = raw[:types_attributes]
      attrs[:types_attributes] = type_rows(rows) if rows.respond_to?(:each_pair)
      @ticket_set.assign_attributes(attrs)
      return false unless @ticket_set.save

      # The rows painted on the set's page; with none sent, what it had,
      # checked again against the types and the chart it has now.
      @ticket_set.take_map!(Ticketing::ZoneMap.parse(params[:zone_map]) || @ticket_set.zone_map)
      true
    rescue ArgumentError
      @ticket_set.errors.add(:base, "Prices must be numbers.")
      false
    end

    # Rows from the form, prices typed as dollars. An empty price stays
    # empty (entered for each production); a new row with no name is no row.
    def type_rows(rows)
      rows.each_pair.filter_map do |key, row|
        row = row.permit(:id, :name, :price, :quantity, :admits, :bundle_of_tier_id, :description, :position, :sells_at, :_destroy).to_h
        next if row["id"].blank? && row["name"].to_s.strip.empty?

        price = row.delete("price").to_s.delete("$,").strip
        row["price_cents"] = price.empty? ? nil : (BigDecimal(price) * 100).round.to_i
        row["quantity"] = row["quantity"].presence
        row["admits"] = row["admits"].presence || 1 if row.key?("admits")
        row["bundle_of_tier_id"] = row["bundle_of_tier_id"].presence if row.key?("bundle_of_tier_id")
        [ key, row ]
      end.to_h
    end

    # A name no other set of this organization has: "Boylesque", then "Boylesque 2".
    def free_name(name)
      taken = Current.organization.ticket_sets.pluck(:name).map(&:downcase)
      return name unless taken.include?(name.downcase)

      (2..).each { |n| return "#{name} #{n}" unless taken.include?("#{name} #{n}".downcase) }
    end

    def org_rooms
      LocationSpace.joins(:location).where(locations: { organization_id: Current.organization.id })
    end
    helper_method :org_rooms

    # The charts a set can be for: usable ones, in rooms of locations still in use.
    def org_charts = Current.organization.seat_charts.pickable
    helper_method :org_charts

    def sets_path = manage_ticketing_settings_section_path(section: "sets")
    helper_method :sets_path

    # Scoped to the current org: a bare find here would reach another org's set.
    def set_ticket_set
      @ticket_set = Current.organization.ticket_sets.includes(:location_space, types: :bundle_of).find(params[:id])
    end
  end
end
