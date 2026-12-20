# frozen_string_literal: true

module PublicApi
  module V1
    # A checkout: seats held for ten minutes and a link where the buyer pays
    # on CocoScout's own page (TicketCheckout). Card numbers never pass
    # through the API. Open the link in a new tab, or over the organization's
    # own page with CocoScout.checkout(checkout_token) from embed.js.
    class CheckoutsController < BaseController
      # The most tickets one key can hold in open checkouts at once. They
      # free up as buyers pay or their ten minutes run out.
      HELD_LIMIT = 50

      # POST /v1/checkouts
      def create
        listing = listing_for(body.require(:show_id))
        quantities = Api::Params.quantities(body)
        box_office_open!
        room_to_hold!(quantities.values.sum)
        # A Pay what you can line may say what the buyer pays for each
        # ticket; without one, the buyer chooses on the checkout page.
        order = TicketCheckout.start!(listing: listing, quantities: quantities, code: body[:discount_code].presence,
                                      channel: "api", client_ip: request.remote_ip, amount_cents: Api::Params.amount_cents(body))
        buyer = body[:buyer].respond_to?(:to_unsafe_h) ? body[:buyer] : {}
        order.update!(api_key: current_key, buyer_name: buyer[:name].to_s.squish.presence || order.buyer_name,
                      buyer_email: buyer[:email].to_s.strip.downcase.presence || order.buyer_email)
        # A test key's order is undone, so its link is the sample checkout page.
        sample = Api::TestMode.on? ? Api::SampleCheckout.url(listing, quantities, body[:discount_code].presence, order.pwyc_amount_cents) : nil
        render_one Api::Presenters.checkout(order, sample_url: sample), status: :created
      rescue TicketCheckout::Error => e
        raise Error.new("cannot_sell", e.message)
      end

      # GET /v1/checkouts/:id
      def show
        render_one Api::Presenters.checkout(current_organization.ticket_orders.where(channel: %w[api online embed]).find(params[:id]))
      end

      private

      def listing_for(show_id)
        show = Show.where(production_id: current_organization.productions.select(:id)).find(show_id)
        show.ticket_listing || raise(Error.new("not_ticketed", "That show isn't set up for tickets."))
      end

      # The buyer pays on the box office's own checkout page, which only
      # takes payment while the box office is open.
      def box_office_open!
        return if current_organization.ticketing_profile&.enabled?

        raise Error.new("box_office_closed",
                        "#{current_organization.name}'s box office isn't open, so nobody could pay. Open it with PUT /v1/box_office (open: true), or in Ticketing settings.")
      end

      def room_to_hold!(asking)
        holds = current_key.ticket_orders.where(status: "pending").where("ticket_orders.expires_at > ?", Time.current)
        held = Ticket.where(ticket_order_id: holds.select(:id), status: "reserved").count
        return if held + asking <= HELD_LIMIT

        wait = [ (holds.minimum(:expires_at) || Time.current) - Time.current, 1 ].max.ceil
        response.headers["Retry-After"] = wait.to_s
        raise Error.new("too_many_held",
                        "This key is holding #{held} #{'ticket'.pluralize(held)} in open checkouts, and #{HELD_LIMIT} is the most at once. They free up as buyers pay or their ten minutes run out.",
                        status: :too_many_requests)
      end
    end
  end
end
