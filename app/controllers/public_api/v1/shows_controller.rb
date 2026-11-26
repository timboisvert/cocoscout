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
