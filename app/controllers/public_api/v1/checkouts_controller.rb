# frozen_string_literal: true

module PublicApi
  module V1
    # A checkout: seats held for ten minutes and a link where the buyer pays
    # on CocoScout's own page (TicketCheckout). Card numbers never pass
    # through the API. Open the link in a new tab, or over the organization's
    # own page with CocoScout.checkout(checkout_token) from embed.js.
    class CheckoutsController < BaseController
      # POST /v1/checkouts
      def create
        listing = listing_for(body.require(:show_id))
        order = TicketCheckout.start!(listing: listing, quantities: Api::Params.quantities(body), code: body[:discount_code].presence,
                                      channel: "online", client_ip: request.remote_ip)
        buyer = body[:buyer].respond_to?(:to_unsafe_h) ? body[:buyer] : {}
        order.update!(api_key: current_key, buyer_name: buyer[:name].to_s.squish.presence || order.buyer_name,
                      buyer_email: buyer[:email].to_s.strip.downcase.presence || order.buyer_email)
        render_one present(order), status: :created
      rescue TicketCheckout::Error => e
        raise Error.new("cannot_sell", e.message)
      end

      # GET /v1/checkouts/:id
      def show
        render_one present(current_organization.ticket_orders.where(channel: %w[online embed]).find(params[:id]))
      end

      private

      def listing_for(show_id)
        show = Show.where(production_id: current_organization.productions.select(:id)).find(show_id)
        show.ticket_listing || raise(Error.new("not_ticketed", "That show isn't set up for tickets."))
      end

      def present(order)
        holding = order.status == "pending" && order.expires_at&.future?
        Api::Presenters.order(order).merge(
          status: holding ? "holding" : (order.status == "pending" ? "expired" : order.status),
          expires_at: holding ? order.expires_at.iso8601 : nil,
          checkout_token: order.token,
          checkout_url: holding ? Api::Presenters.url(:tickets_checkout_url, token: order.token) : nil
        )
      end
    end
  end
end
