# frozen_string_literal: true

module PublicApi
  module V1
    # Orders: one purchase for one show, and every cent of it. Pending holds
    # that were never paid aren't listed; a checkout's own order is read with
    # GET /v1/checkouts/:id.
    class OrdersController < BaseController
      def index
        scope = current_organization.ticket_orders.where.not(status: %w[pending expired])
                                    .includes(:ticket_listing, :ticket_discount_code, tickets: %i[ticket_tier ticket_listing])
        scope = scope.where(ticket_listing_id: listing_ids_for_show(integer_param(:show_id))) if params[:show_id].present?
        scope = scope.where(status: params[:status]) if params[:status].present?
        scope = scope.where(channel: params[:channel]) if params[:channel].present?
        scope = scope.where("LOWER(ticket_orders.buyer_email) = ?", params[:email].to_s.downcase.strip) if params[:email].present?
        scope = scope.where("ticket_orders.buyer_name ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(params[:q].to_s.strip)}%") if params[:q].present?
        scope = scope.where("ticket_orders.updated_at > ?", time_param(:updated_since)) if params[:updated_since].present?
        scope = scope.where("ticket_orders.created_at >= ?", time_param(:from)) if params[:from].present?
        scope = scope.where("ticket_orders.created_at <= ?", time_param(:to)) if params[:to].present?
        paginate(scope) { |order| Api::Presenters.order(order) }
      end

      def show
        render_one Api::Presenters.order(find_order(params[:id]))
      end

      # POST /v1/orders: record a sale paid for outside CocoScout.
      # { show_id, tickets: [{ ticket_type_id, quantity }], paid: "elsewhere", buyer: { name, email }, note, email_tickets }
      def create
        unless body[:paid] == "elsewhere"
          raise Error.new("bad_parameter", "paid must be \"elsewhere\". To sell a ticket the buyer pays for on CocoScout, use POST /v1/checkouts.",
                          status: :bad_request)
        end
        show = Show.where(production_id: current_organization.productions.select(:id)).find(body.require(:show_id))
        listing = show.ticket_listing || raise(Error.new("not_ticketed", "That show isn't set up for tickets."))
        buyer = body[:buyer].respond_to?(:to_unsafe_h) ? body[:buyer] : {}
        order = Api::ElsewhereSale.record!(listing: listing, quantities: Api::Params.quantities(body), buyer_name: buyer[:name],
                                           buyer_email: buyer[:email], api_key: current_key, note: body[:note],
                                           email_tickets: Api::Params.bool(body[:email_tickets], default: true),
                                           amount_cents: Api::Params.amount_cents(body, keys: %w[price_cents amount_cents]))
        render_one Api::Presenters.order(order.reload), status: :created
      rescue TicketCheckout::Error => e
        raise Error.new("cannot_sell", e.message)
      end

      # GET /v1/orders/:id/refund_quote?ticket_codes[]=…&keep_fees=false
      def refund_quote
        order = refundable_order
        quote = TicketOrderRefund.quote(order, ticket_ids: ticket_ids(order), keep_fees: keep_fees?)
        check = TicketOrderRefund.policy_check(order)
        render_one({ order_id: order.id, refund_cents: quote.amount_cents, within_policy: check.within, policy: check.words,
                     tickets: quote.tickets.map { |t| t.respond_to?(:code) ? t.code : t } })
      end

      # POST /v1/orders/:id/refunds { ticket_codes, keep_fees, reason, outside_policy }
      # The card is refunded through CocoScout, so a test key gets the quote
      # and nothing more.
      def refunds
        order = refundable_order
        ids = ticket_ids(order)
        if Api::TestMode.on?
          quote = TicketOrderRefund.quote(order, ticket_ids: ids, keep_fees: keep_fees?)
          return render_one({ test: true, order_id: order.id, refund_cents: quote.amount_cents, refunded: false })
        end

        TicketOrderRefund.issue!(order, ticket_ids: ids, keep_fees: keep_fees?, by: acting_user,
                                        reason: [ body[:reason].presence, "Refunded through #{current_key.attribution}" ].compact.join(" · "),
                                        outside_policy: Api::Params.bool(body[:outside_policy], default: false))
        render_one Api::Presenters.order(order.reload)
      rescue TicketOrderRefund::Error => e
        raise Error.new("cannot_refund", e.message)
      end

      # POST /v1/orders/:id/move { show_id, ticket_codes, email_buyer }
      def move
        order = find_order(params[:id])
        target_show = Show.where(production_id: current_organization.productions.select(:id)).find(body.require(:show_id))
        target = TicketOrderExchange.targets(order).find { |listing| listing.show_id == target_show.id } ||
                 raise(Error.new("cannot_move", "Those tickets can't move to that show. Tickets move to another date of the same production that's on sale."))
        return render_one({ test: true, order_id: order.id, would_move_to: target_show.id, moved: false }) if Api::TestMode.on?

        exchange = TicketOrderExchange.exchange!(order, target: target, ticket_ids: ticket_ids(order), by: acting_user,
                                                        email_them: Api::Params.bool(body[:email_buyer], default: true))
        render_one({ from_order: Api::Presenters.order(order.reload), to_order: Api::Presenters.order(exchange.to_order) })
      rescue TicketOrderExchange::Error => e
        raise Error.new("cannot_move", e.message)
      end

      private

      def refundable_order
        order = find_order(params[:id])
        unless order.money_path == "cocoscout"
          raise Error.new("not_refundable_here", "This order wasn't paid through CocoScout, so there's nothing for CocoScout to refund.")
        end

        order
      end

      def ticket_ids(order)
        codes = Array(params[:ticket_codes].presence || body[:ticket_codes]).map(&:to_s)
        return nil if codes.empty?

        ids = order.tickets.where(code: codes).pluck(:id)
        raise Error.new("bad_parameter", "Some ticket_codes aren't on this order.", status: :bad_request) if ids.size != codes.uniq.size

        ids
      end

      def keep_fees?
        Api::Params.bool(params[:keep_fees] || body[:keep_fees], default: false)
      end

      # By id, or by the code people read out at the door ("K7Q2").
      def find_order(id)
        scope = current_organization.ticket_orders.where.not(status: "expired")
        id.to_s.match?(/\A\d+\z/) ? scope.find(id) : scope.find_by!(code: id.to_s.upcase.delete_prefix("ORD_"))
      end

      def listing_ids_for_show(show_id)
        current_organization.ticket_listings.where(show_id: show_id).select(:id)
      end
    end
  end
end
