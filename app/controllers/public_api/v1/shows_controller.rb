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

      # POST /v1/shows { production_id, starts_at, duration_minutes, location_id, room_id, name, event_type }
      # A date the production's ticketing includes goes on sale with the
      # production's ticket types and schedule, as it does when added on the
      # page (ProductionTicketingDates).
      def create
        production = current_organization.productions.find(body.require(:production_id))
        show = production.shows.new(event_type: body[:event_type].presence || "show")
        assign_show(show, require_time: true)
        like_the_last_date(show, production)
        show.save!
        if (setup = production.production_ticketing)&.enabled?
          ProductionTicketingDates.sync!(setup)
        end
        render_one Api::Presenters.show(show.reload, write: true), status: :created
      end

      # PATCH /v1/shows/:id: a moved date's buyers are told from CocoScout,
      # as when it's moved on the page (the date's ticketing page offers it).
      def update
        show = find_show
        raise Error.new("canceled", "That show was canceled.") if show.canceled

        assign_show(show)
        show.save!
        render_one Api::Presenters.show(show.reload, write: true)
      end

      # POST /v1/shows/:id/cancel: only a date nobody has bought for. With
      # tickets sold, a contract, or class sessions, it's canceled in
      # CocoScout, where the refunds and everyone's emails are in front of you.
      def cancel
        show = find_show
        raise Error.new("canceled", "That show was already canceled.") if show.canceled

        listing = show.ticket_listing
        sold = listing ? listing.ticket_orders.paid_like.count : 0
        if sold.positive? || show.space_rental_id.present? || show.course_offering_id.present?
          raise Error.new("cancel_in_cocoscout",
                          "This show has #{sold.positive? ? "#{sold} #{'order'.pluralize(sold)}" : 'a contract or class sessions'}. Cancel it in CocoScout, where the refunds and everyone's emails are in front of you.",
                          status: :conflict)
        end

        show.update!(canceled: true)
        TicketShowCancellation.cancel_shows!([ show ], subject: nil, body: nil, by: acting_user, refund: false)
        render_one Api::Presenters.show(show.reload, write: true)
      end

      # PUT /v1/shows/:id/ticketing { status: "on_sale"|"paused"|"closed", own_prices: true|false }
      def ticketing
        show = find_show
        listing = show.ticket_listing || raise(Error.new("not_ticketed", "That show isn't set up for tickets. Turn on ticketing for its production in CocoScout first."))
        if body.key?(:own_prices)
          own = Api::Params.bool(body[:own_prices], default: false)
          if own && listing.inherits_tiers
            listing.update!(inherits_tiers: false)
            listing.ticket_tiers.update_all(source_tier_id: nil, updated_at: Time.current)
          elsif !own && !listing.inherits_tiers && (setup = listing.production_ticketing)
            own_tiers = listing.ticket_tiers.active.to_a
            listing.update!(inherits_tiers: true)
            own_tiers.each(&:retire!)
            ProductionTicketingSync.sync!(listing, setup)
          end
        end
        if (to = body[:status].presence)
          allowed = { "on_sale" => %w[draft paused closed], "paused" => %w[on_sale], "closed" => %w[on_sale paused] }
          unless allowed.fetch(to, []).include?(listing.status) || listing.status == to
            raise Error.new("bad_status", "A show that's #{listing.status.humanize(capitalize: false)} can't be made #{to.humanize(capitalize: false)}.")
          end
          listing.update!(status: to)
        end
        render_one Api::Presenters.show(show.reload, write: true)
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

      def assign_show(show, require_time: false)
        if body.key?(:starts_at) || require_time
          show.date_and_time = Time.zone.parse(body.require(:starts_at).to_s) || raise(ArgumentError)
        end
        show.duration_minutes = body[:duration_minutes].presence&.to_i if body.key?(:duration_minutes)
        show.secondary_name = body[:name].to_s.squish.presence if body.key?(:name)
        if body.key?(:location_id)
          show.location = body[:location_id].present? ? current_organization.locations.find(body[:location_id]) : nil
          show.location_space = nil
        end
        if body[:room_id].present?
          location = show.location || raise(Error.new("bad_parameter", "Choose a location_id before a room_id.", status: :bad_request))
          show.location_space = location.location_spaces.find(body[:room_id])
        end
      rescue ArgumentError
        raise Error.new("bad_parameter", "starts_at must look like 2026-12-05T20:00:00-06:00.", status: :bad_request)
      end

      # A new date with no place or length given takes them from the
      # production's latest date, the way "add a date" usually means.
      def like_the_last_date(show, production)
        last = production.shows.where(canceled: false).where.not(id: show.id).order(date_and_time: :desc).first
        return unless last

        unless body.key?(:location_id)
          show.location = last.location
          show.location_space = last.location_space
          show.is_online = last.is_online
          show.online_location_info = last.online_location_info if show.respond_to?(:online_location_info=)
        end
        show.duration_minutes = last.duration_minutes unless body.key?(:duration_minutes)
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
