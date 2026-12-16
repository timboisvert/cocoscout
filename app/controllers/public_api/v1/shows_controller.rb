# frozen_string_literal: true

module PublicApi
  module V1
    # Shows: one date of a production. Public listings are performances
    # (revenue event types) and anything with tickets; rehearsals and meetings
    # come only with event_type=all.
    #
    # A date can be added here, with its production, its place, and its
    # ticketing in the same call (Api::TicketingSetup). It can be moved or
    # canceled here only when it has no cast, staff, contract, sign-ups, or
    # students, through the app's own cancel-or-move (Api::DateChanges; Tim,
    # 2026-12-09). Any other date changes in CocoScout, which takes the
    # manager to notifying each of them (Tim, 2026-11-26).
    class ShowsController < BaseController
      def index
        scope = shows.includes(:production, :location, :location_space, ticket_listing: { ticket_tiers: [] })
        from = time_param(:from) unless params[:from] == "all" # every date, past ones too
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
        view = embed_view
        paginate(scope, order: [ :date_and_time ]) { |show| Api::Presenters.show(show, write: current_key.write?, embed_view: view) }
      end

      def show
        render_one Api::Presenters.show(find_show, write: current_key.write?, embed_view: embed_view)
      end

      # GET /v1/shows/:id/sales
      def sales
        render_one Api::Presenters.show_sales(find_show)
      end

      # POST /v1/shows
      # { production_id | production: { name }, starts_at, duration_minutes,
      #   location_id, room_id | location: { name, address1, … } | online: true,
      #   name, event_type, ticketing: { status, fees, ticket_types } }
      # A date the production's ticketing includes goes on sale with the
      # production's ticket types and schedule, as it does when added on the
      # page (ProductionTicketingDates). With ticketing, the date is set up to
      # sell in the same call: all of it happens, or none of it.
      def create
        show = nil
        Show.transaction do
          production = production_for_new_show
          show = production.shows.new(event_type: body[:event_type].presence || "show")
          assign_show(show, require_time: true)
          place_given = assign_place(show)
          like_the_last_date(show, production, place: !place_given)
          show.save!
          if body[:ticketing].present?
            raise Error.new("bad_parameter", "ticketing is an object like { \"status\": \"on_sale\", \"ticket_types\": […] }.", status: :bad_request) unless body[:ticketing].respond_to?(:to_unsafe_h)

            Api::TicketingSetup.new_date!(show, body[:ticketing])
          elsif (setup = production.production_ticketing)&.enabled?
            ProductionTicketingDates.sync!(setup)
          end
        end
        render_one Api::Presenters.show(Show.find(show.id), write: true), status: :created
      end

      # PUT /v1/shows/:id/ticketing
      # { status: "on_sale"|"paused"|"closed", own_prices: true|false,
      #   fees: "buyer"|"organization"|null, sales_open_at, sales_close_at, max_per_order }
      def ticketing
        show = find_show
        listing = show.ticket_listing ||
                  raise(Error.new("not_ticketed", "That show isn't set up for tickets. Start its production selling first (PUT /v1/productions/#{show.production_id}/ticketing)."))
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
        attrs = {}
        attrs[:fee_mode] = Api::TicketingSetup.fee_mode(body[:fees]) if body.key?(:fees)
        attrs[:on_sale_at] = time_in_body(:sales_open_at) if body.key?(:sales_open_at)
        attrs[:off_sale_at] = time_in_body(:sales_close_at) if body.key?(:sales_close_at)
        attrs[:max_per_order] = body[:max_per_order].presence&.to_i if body.key?(:max_per_order)
        listing.update!(attrs) if attrs.any?
        if (to = body[:status].presence)
          allowed = { "on_sale" => %w[draft paused closed], "paused" => %w[on_sale], "closed" => %w[on_sale paused] }
          unless allowed.fetch(to, []).include?(listing.status) || listing.status == to
            raise Error.new("bad_status", "A show that's #{listing.status.humanize(capitalize: false)} can't be made #{to.humanize(capitalize: false)}.")
          end
          listing.update!(status: to)
        end
        render_one Api::Presenters.show(show.reload, write: true)
      end

      # POST /v1/shows/:id/move { starts_at, duration_minutes, location_id, room_id, email_buyers }
      # The date moves in place, so its tickets go with it, and its buyers
      # are emailed the new time and place unless email_buyers is false.
      # note_to_buyers adds a paragraph of the tool's own to that email.
      def move
        show = find_show
        Api::DateChanges.check!(show, "move")
        note = Api::DateChanges.note(body[:note_to_buyers])
        starts_at = body.key?(:starts_at) ? time_in_body(:starts_at) : show.date_and_time
        raise Error.new("bad_parameter", "starts_at must be in the future.", status: :bad_request) if starts_at.nil? || starts_at <= Time.current

        location = body.key?(:location_id) ? current_organization.locations.find(body.require(:location_id)) : show.location
        room = if body[:room_id].present?
          (location || raise(Error.new("bad_parameter", "Choose a location_id before a room_id.", status: :bad_request))).location_spaces.find(body[:room_id])
        elsif body.key?(:location_id) then location.default_room
        else show.location_space
        end
        minutes = body[:duration_minutes].presence&.to_i || ((show.ends_at - show.date_and_time) / 60).round
        raise Error.new("bad_parameter", "duration_minutes must be more than 0.", status: :bad_request) unless minutes.positive?

        change = Api::DateChanges.move!(show, by: acting_user, starts_at: starts_at, ends_at: starts_at + minutes.minutes,
                                              location: location, room: room, email_buyers: Api::Params.bool(body[:email_buyers], default: true), note: note)
        render_one({ show: Api::Presenters.show(Show.find(show.id), write: true), change: change })
      end

      # POST /v1/shows/:id/cancel
      # Ticket sales stop; every buyer who paid by card through CocoScout is
      # refunded in full and emailed, pass holders get their credits back,
      # and comps are canceled. With cards to refund, the refunds run after
      # the answer (202, and show.canceled when it's done), and a test key
      # gets what would be refunded and nothing more. There is no cancel
      # without the refunds or the emails; note_to_buyers adds a paragraph
      # of the tool's own to each email.
      def cancel
        show = find_show
        Api::DateChanges.check!(show, "cancel")
        note = Api::DateChanges.note(body[:note_to_buyers])
        refunding = Api::DateChanges.refunding(show)
        if Api::TestMode.on? && refunding[:orders].positive?
          return render_one({ test: true, show_id: show.id, canceled: false, would_refund_orders: refunding[:orders], would_refund_cents: refunding[:cents] })
        end

        change = Api::DateChanges.cancel!(show, by: acting_user, later: refunding[:orders].positive?, note: note)
        render_one({ show: Api::Presenters.show(Show.find(show.id), write: true), change: change }, status: change[:status] == "working" ? :accepted : :ok)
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

      # The production a new date belongs to: one named by id, or one by
      # name, which is found among the organization's productions (whatever
      # the capitals) or made.
      def production_for_new_show
        return current_organization.productions.find(body[:production_id]) if body[:production_id].present?

        given = body[:production].respond_to?(:to_unsafe_h) ? body[:production] : {}
        name = given[:name].to_s.squish
        raise Error.new("missing_parameter", "production_id is required, or production with a name.", status: :bad_request) if name.blank?

        current_organization.productions.where(archived_at: nil).find_by("LOWER(name) = ?", name.downcase) ||
          current_organization.productions.create!(name: name, tagline: given[:tagline], description: given[:description].presence)
      end

      # online: true, or location: { name, address1, city, state, postal_code }
      # (found by name, or made). True when the request gave the place.
      def assign_place(show)
        if Api::Params.bool(body[:online], default: false)
          show.is_online = true
          show.location = nil
          show.location_space = nil
          show.online_location_info = body[:online_info].to_s.squish.presence if show.respond_to?(:online_location_info=)
          return true
        end
        return body.key?(:location_id) unless body[:location].respond_to?(:to_unsafe_h)

        given = body[:location]
        name = given[:name].to_s.squish
        raise Error.new("missing_parameter", "location needs a name.", status: :bad_request) if name.blank?

        # By its name, or another name its venue goes by.
        known = current_organization.locations.active.includes(:venue).order(:id)
        location = known.find_by("LOWER(locations.name) = ?", name.downcase) ||
                   known.detect { |one| one.venue&.names.to_a.any? { |other| VenueWords.same_name?(other, name) } } ||
                   current_organization.locations.create!(Api::Params.location_attributes(given).merge(name: name))
        show.is_online = false
        show.location = location
        # No room named: the location's one room, or the entire venue where it has several (Show#default_room's rule).
        show.location_space = if body[:room_id].present? then location.location_spaces.find(body[:room_id])
        elsif !location.several_rooms? then location.default_room
        end
        true
      end

      def time_in_body(name)
        raw = body[name]
        return nil if raw.blank?

        Time.zone.parse(raw.to_s) || raise(ArgumentError)
      rescue ArgumentError
        raise Error.new("bad_parameter", "#{name} must look like 2026-12-05T20:00:00-06:00.", status: :bad_request)
      end

      def assign_show(show, require_time: false)
        if require_time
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
      def like_the_last_date(show, production, place: true)
        last = production.shows.where(canceled: false).where.not(id: show.id).order(date_and_time: :desc).first
        return unless last

        if place && !body.key?(:location_id)
          show.location = last.location
          show.location_space = last.location_space
          show.is_online = last.is_online
          show.place_to_be_announced = last.place_to_be_announced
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
