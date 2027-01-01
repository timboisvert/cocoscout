# frozen_string_literal: true

# Transferring tickets, for the people it happens to (1.7 plan §6). No
# sign-in: a buyer transfers one ticket from their order page (its private
# link is the key, as everywhere on it), and whoever received tickets has
# a page of their own at /tickets/my-tickets/<token>, from their email: the
# codes, Add to Wallet, the PDF, and the calendar file. Nothing there
# transfers a ticket again.
class TicketTransfersController < ApplicationController
  include TicketingEmbeddable

  allow_unauthenticated_access
  # The order's token is the key, and the embed has no session cookie (see
  # TicketCheckoutsController).
  skip_forgery_protection only: :create

  before_action :set_holder_page, only: %i[show pdf calendar]

  # "Transfer it", in the order page's Transfer this ticket window.
  def create
    order = TicketOrder.find_by!(token: params[:token])
    use_time_zone_of(order.organization)
    ticket = order.tickets.find(params[:ticket_id])
    transfer = TicketTransfers.transfer!(ticket, name: params[:name], email: params[:email], note: params[:note])
    redirect_to tickets_order_path(token: order.token, **embed_params), notice: "#{transfer.to_name} was emailed the ticket.", status: :see_other
  rescue TicketTransfers::Error => e
    redirect_to tickets_order_path(token: order.token, **embed_params), alert: e.message, status: :see_other
  end

  def show
  end

  def pdf
    document = TicketPdf.new(@tickets.map(&:ticket_order).uniq, only: @tickets.map(&:id))
    return redirect_to(tickets_transferred_path(token: params[:token]), alert: "There are no tickets here to download.") unless document.tickets?

    send_data document.render, filename: "tickets-#{@order.code}.pdf", type: "application/pdf", disposition: "attachment"
  end

  def calendar
    show = @listing.show
    ics = Ticketing::Calendar.ics([ {
      uid: "ticket-transfer-#{@transfer.id}@cocoscout.com", starts: show.date_and_time, ends: @listing.ends_at || (show.date_and_time + 2.hours),
      summary: @listing.display_title, location: Ticketing::Calendar.place(show),
      description: "Your tickets: #{tickets_transferred_url(token: @transfer.token)}"
    } ])
    send_data ics, filename: "#{@listing.slug}.ics", type: "text/calendar"
  end

  private

  # Everything one person holds under this page. A gift that hasn't been
  # sent yet has no page: its link hasn't gone out.
  def set_holder_page
    @transfers = TicketTransfer.where(token: params[:token]).sent
                               .includes(:ticket_order, ticket: { ticket_listing: [ :organization, :production, { show: %i[location location_space] } ] },
                                                        held_tickets: [ :ticket_tier, :ticket_pass, :bundle_tier, :seat, :seat_section, :ticket_order,
                                                                        { ticket_listing: [ :organization, :production, { show: %i[location location_space] } ] } ])
                               .order(:id).to_a
    raise ActiveRecord::RecordNotFound if @transfers.empty?

    @transfer = @transfers.first
    @order = @transfer.ticket_order
    @tickets = @transfers.select(&:live?).filter_map(&:current_ticket)
    @listing = (@tickets.first || @transfer.ticket).ticket_listing
    @ticketing_profile = TicketingProfile.for(@listing.organization)
    @page_colors = with_embed_colors(PageColors.for(@ticketing_profile, @listing.production_ticketing, @listing))
    use_time_zone_of(@listing.organization)
  end
end
