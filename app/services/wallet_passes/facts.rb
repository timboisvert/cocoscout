# frozen_string_literal: true

module WalletPasses
  # What a pass says about one ticket, read from the ticket as it is now:
  # the same words for Apple's pass and Google's.
  class Facts
    attr_reader :ticket, :order, :listing, :show, :organization

    def initialize(ticket)
      @ticket = ticket
      @order = ticket.ticket_order
      @listing = ticket.ticket_listing
      @show = listing.show
      @organization = listing.organization
    end

    def title = listing.display_title

    def zone = ActiveSupport::TimeZone[organization.time_zone.presence || TimeZones.default]

    def starts_at = show.date_and_time.in_time_zone(zone)

    def ends_at = (listing.ends_at || (show.date_and_time + 2.hours)).in_time_zone(zone)

    # "Friday, January 8 · 7:30 PM", as the order page says it.
    def when_words = starts_at.strftime("%A, %B %-d · %-l:%M %p")

    def venue = show.location&.name

    def room = show.room_name

    # "The Den Theatre · Mainstage", or the one of them there is.
    def place = [ venue, room ].compact.uniq.join(" · ").presence

    def address = show.location&.full_address.presence

    def seat = ticket.seat_label

    def type = ticket.type_and_amount

    def holder = ticket.holder_name.presence || order.buyer_name.presence

    def code_url = routes.tickets_ticket_url(code: ticket.code, **url_options)

    def order_url = routes.tickets_order_url(token: order.token, **url_options)

    def colors
      @colors ||= PageColors.for(TicketingProfile.for(organization), listing.production_ticketing, listing)
    end

    # :active while it gets someone in; :used once they're checked in;
    # :inactive when it was refunded, voided, or moved, or its date was canceled.
    def state
      return :inactive if show.canceled || !Ticket::SOLD_STATUSES.include?(ticket.status)

      ticket.checked_in? ? :used : :active
    end

    def active? = state != :inactive

    # The line a pass that no longer gets anyone in carries.
    def inactive_words
      return nil if active?
      return "This show was canceled." if show.canceled

      case ticket.status
      when "exchanged" then "This ticket was replaced. The new tickets came by email."
      else "This ticket is no longer valid."
      end
    end

    def logo = organization.logo.attached? ? organization.logo : nil

    # The show's picture: its poster where it has one (the thumbnail).
    def poster
      image = show.ticket_page_image
      image&.attachment
    rescue StandardError
      nil
    end

    private

    def routes = Rails.application.routes.url_helpers

    def url_options = Rails.application.config.action_mailer.default_url_options || { host: "localhost", port: 3000 }
  end
end
