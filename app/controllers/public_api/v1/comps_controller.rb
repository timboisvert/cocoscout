# frozen_string_literal: true

module PublicApi
  module V1
    # Comps: free tickets with the usual email and QR codes, counted against
    # the date's comps (TicketComps). Recorded as issued by the key's maker.
    class CompsController < BaseController
      # POST /v1/comps { show_id, guests: [{ name, email, ticket_type_id, quantity }], note, email_tickets }
      def create
        show = Show.where(production_id: current_organization.productions.select(:id)).find(body.require(:show_id))
        listing = show.ticket_listing || raise(Error.new("not_ticketed", "That show isn't set up for tickets."))
        tiers = listing.ticket_tiers.active.index_by(&:id)
        rows = body[:guests]
        raise Error.new("missing_parameter", "guests is required: a list like [{ \"name\": \"Dana Ortiz\", \"ticket_type_id\": 912, \"quantity\": 2 }].", status: :bad_request) unless rows.is_a?(Array) && rows.any?

        guests = rows.map do |row|
          tier = tiers[row[:ticket_type_id].to_i] || raise(Error.new("bad_parameter", "Ticket type #{row[:ticket_type_id]} isn't on this show.", status: :bad_request))
          TicketComps::Guest.new(name: row[:name].to_s, email: row[:email].to_s.strip.presence, tier: tier, quantity: (row[:quantity] || 1).to_i)
        end
        orders = TicketComps.give!(listing, guests, by: acting_user || current_organization.owner,
                                   note: [ body[:note].presence, "Issued by #{current_key.attribution}" ].compact.join(" · "),
                                   email_them: Api::Params.bool(body[:email_tickets], default: true))
        TicketOrder.where(id: orders.map(&:id)).update_all(api_key_id: current_key.id)
        render_one({ data: orders.map { |o| Api::Presenters.order(o.reload) } }, status: :created)
      rescue TicketComps::Error => e
        raise Error.new("cannot_comp", e.message)
      end
    end
  end
end
