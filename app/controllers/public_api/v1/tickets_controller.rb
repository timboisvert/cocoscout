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

      # POST /v1/tickets/:code/check_in: the same answers the door phone gets.
      def check_in
        ticket = find_ticket
        result = TicketDoor.new(ticket.ticket_listing, acting_user).check_in(ticket.code)
        status = result.kind == :admitted ? :ok : :unprocessable_content
        render json: { result: result.kind.to_s, message: result.message, ticket: Api::Presenters.ticket(result.ticket&.reload || ticket) }, status: status
      end

      # DELETE /v1/tickets/:code/check_in: take a check-in back.
      def uncheck
        ticket = find_ticket
        TicketDoor.new(ticket.ticket_listing, acting_user).uncheck([ ticket ])
        render_one({ result: "unchecked", ticket: Api::Presenters.ticket(ticket.reload) })
      end

      private

      def find_ticket
        # A replaced ticket's code is the ticket that replaced it.
        Ticket.where(ticket_listing_id: current_organization.ticket_listings.select(:id)).find_by!(code: params[:code].to_s).current
      end
    end
  end
end
