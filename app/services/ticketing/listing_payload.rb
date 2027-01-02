# frozen_string_literal: true

module Ticketing
  # The one description of a listing: what the show is, when and where, who
  # can come, and what each ticket costs all-in. The public page's
  # search-engine data reads from it today; other ticket sites will get the
  # same description later, so every place a show appears says the same thing.
  class ListingPayload
    def self.for(listing)
      new(listing).to_h
    end

    def initialize(listing)
      @listing = listing
      @show = listing.show
      # One clock for the whole description, so a date and its ticket types
      # can't disagree about whether sales have opened.
      @at = Time.current
    end

    def to_h
      inventory = @listing.inventory
      sold_out = inventory.sold_out?
      {
        title: @listing.display_title,
        production: @listing.production.name,
        description: @listing.effective_description&.to_plain_text,
        description_html: @listing.effective_description&.to_s,
        organizer: @listing.organization.name,
        starts_at: @listing.starts_at&.iso8601,
        ends_at: @listing.ends_at&.iso8601,
        selling: @listing.selling?(@at),
        sold_out: sold_out,
        waitlist: @listing.waitlist_open?(inventory),
        online: @show.is_online,
        rescheduled_from: @listing.rescheduled_from&.iso8601,
        performers: @listing.effective_performers,
        minimum_age: @listing.effective_minimum_age,
        venue: venue,
        currency: "usd",
        fee_mode: @listing.effective_fee_mode,
        seating: seating(inventory),
        tiers: @listing.ticket_tiers.active.reject(&:hidden).reject(&:unlisted?).select(&:sells_online?).map { |tier| tier_payload(tier, inventory, sold_out) }
      }
    end

    private

    def venue
      location = @show.location
      return nil unless location

      venue_record = location.venue

      {
        name: location.name,
        room: @show.room_name,
        address1: location.address1,
        address2: location.address2,
        city: location.city,
        state: location.state,
        postal_code: location.postal_code,
        # The shared venue's own facts (Venue, corrected only by CocoScout).
        country: venue_record&.country.presence || "US",
        phone: venue_record&.phone.presence,
        website: venue_record&.website.presence,
        google_place_id: venue_record&.google_place_id.presence,
        lat: venue_record&.lat,
        lng: venue_record&.lng
      }
    end

    # How the date seats: general admission, or a chart with its sections
    # and what's left in each.
    def seating(inventory)
      return { mode: "general" } unless @listing.seated?

      seating = inventory.seating
      {
        mode: @listing.effective_seating_mode, chart: @listing.effective_seat_chart.name,
        sections: @listing.effective_seat_chart.sections.map do |section|
          { name: section.name, kind: section.kind,
            remaining: section.standing? ? section.standing_capacity - seating.standing_taken([ section.id ]) : seating.seats.values.count { |s| s.seat_section_id == section.id && !seating.taken?(s.id) && !s.killed } }
        end
      }
    end

    # When this ticket could first be bought: the later of the tier's own
    # start and the date's, else when the date was listed.
    def on_sale_from(tier)
      [ tier.sales_start_at, @listing.on_sale_at ].compact.max || @listing.created_at
    end

    # What a ticket site or a search engine may say about purchasing this
    # ticket type online, from the same rules the ticket page sells by:
    # "pre_order" before its sales open (the date's, or the type's own),
    # "sold_out" when the date is sold out or the type has none left, else
    # "in_stock". nil is no offer at all: the date is canceled, a draft,
    # paused, past, or closed online (after its last moment of online sales too),
    # or the type's own sales are over.
    def offer(tier, remaining, date_sold_out)
      return nil unless @listing.status == "on_sale" && !@show.canceled
      # A past date's page stays up, with nothing for sale.
      return nil if @show.date_and_time && @show.date_and_time <= @at
      return nil if @listing.off_sale_at && @listing.off_sale_at <= @at
      return nil if tier.sales_end_at && tier.sales_end_at <= @at
      return "sold_out" if date_sold_out || tier.marked_sold_out? || remaining&.zero?
      return nil unless tier.available?
      return "pre_order" if [ @listing.on_sale_at, tier.sales_start_at ].compact.any? { |opens| opens > @at }

      "in_stock"
    end

    def tier_payload(tier, inventory, date_sold_out)
      remaining = inventory.remaining(tier: tier)
      {
        id: tier.id,
        name: tier.name,
        # "fixed", or "pay_what_you_can" (each buyer chooses what they pay;
        # the prices are then the minimum, 0 with none).
        pricing: tier.pricing,
        description: tier.description,
        price_cents: tier.current_price_cents(@listing),
        list_price_cents: tier.price_cents,
        all_in_price_cents: TicketPricing.all_in_price_cents(@listing, tier),
        remaining: remaining,
        selling: tier.selling?(@at),
        offer: offer(tier, remaining, date_sold_out),
        on_sale_from: on_sale_from(tier)&.iso8601
      }
    end
  end
end
