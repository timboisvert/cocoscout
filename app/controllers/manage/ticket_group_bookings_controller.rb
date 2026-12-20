# frozen_string_literal: true

module Manage
  # One group on its date (advanced ticketing plan §3): the form that holds
  # its seats, and its page: the dates that matter, the block and where it
  # sits, the names, the invoice (send it, remind, record a check), and the
  # two hand controls (issue tickets early, let the seats go). Every group
  # together is Manage::TicketGroupSalesController.
  class TicketGroupBookingsController < Manage::TicketingBaseController
    before_action :set_listing
    before_action :set_booking, only: %i[show update issue release names send_invoice payment seats move_seats]

    # A date's groups are the board, narrowed to the date.
    def index
      flash.keep
      redirect_to manage_ticket_group_sales_path(date: @listing.id)
    end

    def new
      @booking = @listing.group_bookings.new(seat_count: 20, comp_count: 2, due_on: Date.current + 14, release_on: default_release_on)
      @send_invoice = true
      load_tiers
    end

    def create
      attrs = booking_params
      tier = @listing.ticket_tiers.active.find_by(id: attrs.delete(:ticket_tier_id))
      attrs[:ticket_tier] = tier
      # Pay what you can: the field starts empty, and an empty one is asked for (GroupSales.book!).
      typed = attrs.key?(:price) ? attrs.delete(:price).to_s.delete("$,").strip : nil
      attrs[:price_cents] = if typed.nil? then (tier&.price_cents unless tier&.pay_what_you_can?)
      elsif typed.empty? && tier&.pay_what_you_can? then nil
      else (typed.to_f * 100).round
      end
      @send_invoice = params[:send_invoice] != "0"
      @booking = Ticketing::GroupSales.book!(@listing, attrs, by: Current.user, send_invoice: @send_invoice)
      held = "#{helpers.pluralize(@booking.seats, 'seat')} held for #{@booking.name}."
      redirect_to manage_ticket_listing_group_path(@listing, @booking),
                  notice: @send_invoice ? "#{held} The invoice and the group's page went to #{@booking.contact_email}." : "#{held} Nothing was emailed; send the invoice when you are ready."
    rescue Ticketing::GroupSales::Error => e
      @booking = @listing.group_bookings.new(attrs.except(:ticket_tier).merge(ticket_tier: tier))
      load_tiers
      flash.now[:alert] = e.message
      render :new, status: :unprocessable_entity
    end

    def show
      @invoice = @booking.invoice
      @document = @invoice&.document
    end

    # The dates, and the seats and price while no money has come in.
    def update
      attrs = params.require(:ticket_group_booking).permit(:seat_count, :comp_count, :price, :due_on, :release_on, :notes).to_h.symbolize_keys
      attrs[:price_cents] = (attrs.delete(:price).to_s.delete("$,").to_f * 100).round if attrs.key?(:price)
      attrs = attrs.except(:seat_count, :comp_count, :price_cents) unless @booking.numbers_changeable?
      was = @booking.attributes.slice("seat_count", "comp_count", "price_cents", "due_on", "release_on")
      emailed = @booking.invoice_sent?
      Ticketing::GroupSales.change!(@booking, attrs, by: Current.user)
      emailed &&= @booking.attributes.slice(*was.keys) != was
      redirect_to manage_ticket_listing_group_path(@listing, @booking), notice: "#{@booking.name}'s booking is changed.#{" #{@booking.contact_name} was emailed the new details." if emailed}"
    rescue Ticketing::GroupSales::Error => e
      redirect_to manage_ticket_listing_group_path(@listing, @booking), alert: e.message
    end

    # The invoice the first time, a reminder after that.
    def send_invoice
      sent = Ticketing::GroupSales.send_invoice!(@booking, by: Current.user)
      words = { invoice: "The invoice and the group's page went to #{@booking.contact_email}.", reminder: "A reminder went to #{@booking.contact_email}." }[sent]
      redirect_back fallback_location: manage_ticket_listing_group_path(@listing, @booking), **(words ? { notice: words } : { alert: "There is no email address to send it to." })
    rescue Ticketing::GroupSales::Error => e
      redirect_back fallback_location: manage_ticket_listing_group_path(@listing, @booking), alert: e.message
    end

    # A check, cash, or another payment that came in by hand. Paid in full,
    # the block becomes tickets (Invoice#receive!).
    def payment
      invoice = @booking.invoice
      here = manage_ticket_listing_group_path(@listing, @booking)
      return redirect_to(here, alert: "You can look at invoices but not change them.") unless OrganizationAccess.allows?(Current.user, Current.organization, :bills_invoices, :manage)
      return redirect_to(here, alert: "This invoice is #{invoice ? invoice.status : 'gone'}.") unless invoice&.open?

      cents = (params[:amount].to_s.delete("$,").to_f * 100).round
      cents = invoice.unpaid_cents if cents <= 0
      on = Date.parse(params[:on].presence || Date.current.iso8601) rescue Date.current
      invoice.receive!(on: on, amount_cents: cents, via: params[:via].presence_in(InvoicePayment::VIA.keys - [ "online" ]) || "check", by: Current.user, reference: params[:reference].presence)
      InvoiceDelivery.send_receipt!(invoice) if invoice.reload.paid?
      redirect_to here, notice: invoice.paid? ? "Paid in full. #{@booking.name}'s tickets are issued." : "#{helpers.number_to_currency(cents / 100.0)} recorded; #{helpers.number_to_currency(invoice.unpaid_cents / 100.0)} is still owed."
    end

    # The block's seats on the date's chart, to move it.
    def seats
      return redirect_to(manage_ticket_listing_group_path(@listing, @booking), alert: "This group's seats are not on a chart.") unless @booking.booked? && @booking.seat_hold

      @payload = Ticketing::GroupSales.seats_payload(@booking)
      @held = @booking.held_seats
    end

    def move_seats
      Ticketing::GroupSales.move_seats!(@booking, params[:seat_ids])
      redirect_to manage_ticket_listing_group_path(@listing, @booking), notice: "#{@booking.name} now holds #{@booking.seats_words(@booking.reload.held_seats)}."
    rescue Ticketing::GroupSales::Error => e
      redirect_to manage_seats_ticket_listing_group_path(@listing, @booking), alert: e.message
    end

    def issue
      # A group given its tickets before paying has the invoice in hand.
      Ticketing::GroupSales.send_invoice!(@booking, by: Current.user) if @booking.booked? && @booking.invoice&.open? && !@booking.invoice_sent? && !@booking.paid?
      Ticketing::GroupSales.ticket!(@booking, by: Current.user)
      redirect_to manage_ticket_listing_group_path(@listing, @booking), notice: "Tickets issued to #{@booking.name}#{@booking.paid? ? '' : '; the invoice stays open until it is paid'}."
    rescue Ticketing::GroupSales::Error => e
      redirect_to manage_ticket_listing_group_path(@listing, @booking), alert: e.message
    end

    def release
      Ticketing::GroupSales.release!(@booking, canceled: true, by: Current.user)
      redirect_to manage_ticket_group_sales_path, notice: "#{@booking.name}'s seats are back on sale and the invoice is canceled."
    end

    def names
      Ticketing::GroupSales.name!(@booking, params[:names])
      redirect_to manage_ticket_listing_group_path(@listing, @booking), notice: "Names saved."
    end

    private

    def set_listing
      @listing = Current.organization.ticket_listings.includes(:production, show: :location).find(params[:id])
    end

    def set_booking
      @booking = @listing.group_bookings.includes(:invoice, :ticket_tier, :ticket_order).find_by!(token: params[:token].to_s)
    end

    def load_tiers
      @tiers = @listing.ticket_tiers.active.reject(&:bundle?)
    end

    # A week before the show, or the due date when that's later, never past
    # the show.
    def default_release_on
      showday = @listing.show.date_and_time.to_date
      [ [ showday - 7, Date.current + 14 ].max, showday ].min
    end

    def booking_params
      params.require(:ticket_group_booking).permit(:name, :contact_name, :contact_email, :contact_phone, :seat_count, :comp_count, :ticket_tier_id, :price, :due_on, :release_on, :notes).to_h.symbolize_keys
    end
  end
end
