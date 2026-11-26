# frozen_string_literal: true

module PublicApi
  module V1
    # Tickets: one admission each, by the code in its QR. Listed per show, it's
    # the guest list.
    class TicketsController < BaseController
      def index
        scope = Ticket.where(ticket_listing_id: current_organization.ticket_listings.select(:id))
                      .where(status: params[:status].presence || Ticket::SOLD_STATUSES)
                      .includes(:ticket_tier, :ticket_listing, :ticket_order)
        if params[:show_id].present?
          scope = scope.where(ticket_listing_id: current_organization.ticket_listings.where(show_id: integer_param(:show_id)).select(:id))
        end
        scope = scope.where.not(checked_in_at: nil) if params[:checked_in].to_s == "true"
        scope = scope.where(checked_in_at: nil) if params[:checked_in].to_s == "false"
        scope = scope.where("tickets.updated_at > ?", time_param(:updated_since)) if params[:updated_since].present?
        paginate(scope) { |ticket| Api::Presenters.ticket(ticket) }
      end

      def show
        render_one Api::Presenters.ticket(find_ticket)
      end

      private

      def find_ticket
        Ticket.where(ticket_listing_id: current_organization.ticket_listings.select(:id)).find_by!(code: params[:code].to_s)
      end
    end
  end
end
