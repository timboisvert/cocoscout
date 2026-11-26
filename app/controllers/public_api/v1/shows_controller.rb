# frozen_string_literal: true

module PublicApi
  module V1
    # Shows: one date of a production. Public listings are performances
    # (revenue event types) and anything with tickets; rehearsals and meetings
    # come only with event_type=all.
    class ShowsController < BaseController
      def index
        scope = shows.includes(:production, :location, :location_space, ticket_listing: { ticket_tiers: [] })
        from = time_param(:from)
        to = time_param(:to)
        scope = scope.where(date_and_time: (from || Time.current.beginning_of_day)..) unless params[:from] == "all" || (from.nil? && params[:status] == "past")
        scope = scope.where(date_and_time: ..(to.to_date == to ? to.end_of_day : to)) if to
        scope = scope.where(production_id: integer_param(:production_id)) if params[:production_id].present?
        scope = scope.where("shows.updated_at > ?", time_param(:updated_since)) if params[:updated_since].present?
        scope = scope.where(canceled: false) unless params[:include_canceled].to_s == "true" || params[:status] == "canceled"
        unless params[:event_type].to_s == "all"
          scope = scope.left_joins(:ticket_listing)
                       .where("shows.event_type IN (?) OR ticket_listings.id IS NOT NULL", EventTypes.revenue_event_types)
        end
        scope = with_status(scope, params[:status]) if params[:status].present?
        paginate(scope, order: [ :date_and_time ]) { |show| Api::Presenters.show(show, write: current_key.write?) }
      end

      def show
        render_one Api::Presenters.show(find_show, write: current_key.write?)
      end

      # GET /v1/shows/:id/sales
      def sales
        render_one Api::Presenters.show_sales(find_show)
      end

      # PUT /v1/shows/:id/sold_elsewhere
      # { source_id | source: "Hot Tix", ticket_types: [{ ticket_type_id, tickets, amount_cents }] }
      # The whole truth for that site on this show, as on the show's page:
      # a type left out sold nothing there. Feeds that site's Show Financials row.
      def sold_elsewhere
        show = find_show
        listing = show.ticket_listing || raise(Error.new("not_ticketed", "That show isn't set up for tickets."))
        sources = current_organization.ticket_sources.hand_made.active
        source = if body[:source_id].present? then sources.find(body[:source_id])
        elsif body[:source].present? then sources.find_by("LOWER(name) = ?", body[:source].to_s.downcase.strip) ||
                                           raise(Error.new("unknown_source", "#{body[:source]} isn't one of your ticket sources. Add it in Money settings → Ticket sources.", status: :not_found))
        else raise Error.new("missing_parameter", "source_id or source is required.", status: :bad_request)
        end
        tiers = TicketOutsideSales.tiers_for(listing).index_by(&:id)
        cells = Array(body[:ticket_types]).to_h do |row|
          tier = tiers[row[:ticket_type_id].to_i] || raise(Error.new("bad_parameter", "Ticket type #{row[:ticket_type_id]} can't be sold elsewhere for this show.", status: :bad_request))
          [ tier.id.to_s, { "tickets" => row[:tickets].to_i.to_s, "amount" => format("%.2f", row[:amount_cents].to_i / 100.0) } ]
        end
        TicketOutsideSales.record!(listing, { source.id => cells })
        render_one Api::Presenters.show_sales(show.reload)
      end

      private

      def shows
        Show.where(production_id: current_organization.productions.select(:id))
      end

      def find_show
        shows.find(params[:id])
      end

      # on_sale includes dates that have sold out since (their status says
      # sold_out), so a "Buy tickets" list can show them as sold out.
      def with_status(scope, status)
        now = Time.current
        listed = scope.joins(:ticket_listing)
        case status
        when "on_sale"
          listed.where(canceled: false, ticket_listings: { status: "on_sale" }).where("shows.date_and_time > ?", now)
                .where("ticket_listings.on_sale_at IS NULL OR ticket_listings.on_sale_at <= ?", now)
                .where("ticket_listings.off_sale_at IS NULL OR ticket_listings.off_sale_at > ?", now)
        when "scheduled" then listed.where(ticket_listings: { status: "on_sale" }).where("ticket_listings.on_sale_at > ?", now)
        when "draft", "paused" then listed.where(ticket_listings: { status: status })
        when "door_only" then listed.where(ticket_listings: { status: "closed" })
        when "not_ticketed" then scope.where.missing(:ticket_listing)
        when "canceled" then scope.where(canceled: true)
        when "past" then scope.where("shows.date_and_time < ?", now)
        else raise Error.new("bad_parameter", "status must be on_sale, scheduled, draft, paused, door_only, not_ticketed, canceled, or past.", status: :bad_request)
        end
      end
    end
  end
end
