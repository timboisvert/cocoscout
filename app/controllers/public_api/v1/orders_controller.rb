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
        scope = scope.where("ticket_orders.updated_at > ?", time_param(:updated_since)) if params[:updated_since].present?
        scope = scope.where("ticket_orders.created_at >= ?", time_param(:from)) if params[:from].present?
        scope = scope.where("ticket_orders.created_at <= ?", time_param(:to)) if params[:to].present?
        paginate(scope) { |order| Api::Presenters.order(order) }
      end

      def show
        render_one Api::Presenters.order(find_order(params[:id]))
      end

      private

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
