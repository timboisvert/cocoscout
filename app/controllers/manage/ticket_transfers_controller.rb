# frozen_string_literal: true

module Manage
  # Transferring tickets from an order's page (1.7 plan §6): a manager
  # transfers a ticket for a buyer, whatever the box office's switch and the
  # cutoff say, and takes a transferred ticket back (TicketTransfers).
  class TicketTransfersController < Manage::TicketingBaseController
    before_action :set_order

    def create
      ticket = @order.tickets.find(params[:ticket_id])
      transfer = TicketTransfers.transfer!(ticket, name: params[:name], email: params[:email], note: params[:note], by: Current.user)
      redirect_to manage_ticket_order_path(@order.id), notice: "#{transfer.to_name} was emailed the ticket."
    rescue TicketTransfers::Error => e
      redirect_to manage_ticket_order_path(@order.id), alert: e.message
    end

    def take_back
      transfer = @order.ticket_transfers.find(params[:id])
      TicketTransfers.take_back!(transfer, by: Current.user)
      buyer = transfer.from_name.presence || "the buyer"
      redirect_to manage_ticket_order_path(@order.id), notice: "The ticket is #{helpers.possessive(buyer)} again. #{transfer.to_name} and #{buyer} were both emailed."
    rescue TicketTransfers::Error => e
      redirect_to manage_ticket_order_path(@order.id), alert: e.message
    end

    private

    def set_order
      @order = Current.organization.ticket_orders.includes(ticket_listing: %i[show production]).find(params[:order_id])
    end
  end
end
