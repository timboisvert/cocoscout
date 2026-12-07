# frozen_string_literal: true

# What an email can say about a date's tickets, read at the moment it is
# asked: whether it is on sale and where, its lowest price, and how many
# seats are left. A newsletter's "A show" block reads it as each copy is
# drawn (so "58 seats left" is counted when the email goes out, never when it
# was written), the new email page reads it to list the dates coming up, and
# the check before sending reads it to catch a date that has sold out.
#
# The seller is whoever FollowerEmailTickets finds: this organization's own
# box office, the organization that sells the date under a contract, or
# another site (whose price and seats nothing here knows).
class EmailShowFacts
  # state: :on_sale, :sold_out, :not_yet (a page on CocoScout that isn't
  # selling right now), :elsewhere (sold on another site), or :none.
  Facts = Struct.new(:sold, :state, :seats_left, :price, keyword_init: true) do
    def on_sale? = state == :on_sale
    def sold_out? = state == :sold_out

    # "58 seats left", when the date has a known number of seats.
    def seats_words
      return nil unless on_sale? && seats_left

      "#{ActiveSupport::NumberHelper.number_to_delimited(seats_left)} #{seats_left == 1 ? 'seat' : 'seats'} left"
    end

    # The pill beside a date on the new email page.
    def state_words
      { on_sale: "On sale", sold_out: "Sold out", elsewhere: "Tickets on another site" }.fetch(state, "Not on sale yet")
    end
  end

  # `sold` when the caller has already found who sells it. `cached` keeps
  # the counting for under a minute, for a send that draws the same date
  # into thousands of copies.
  def self.for(show, organization, at: Time.current, sold: :find, cached: false)
    sold = FollowerEmailTickets.for(show, organization) if sold == :find
    return Facts.new(state: :none) unless sold
    return Facts.new(sold: sold, state: :elsewhere) unless sold.cocoscout?

    listing = sold.listing
    return Facts.new(sold: sold, state: :not_yet) unless listing.selling?(at)

    numbers = cached ? Rails.cache.fetch([ "email-show-facts", listing.id ], expires_in: 45.seconds) { numbers_for(listing) } : numbers_for(listing)
    Facts.new(sold: sold, state: numbers[:sold_out] ? :sold_out : :on_sale, seats_left: numbers[:seats_left], price: numbers[:price])
  end

  def self.numbers_for(listing)
    inventory = listing.inventory
    helpers = ApplicationController.helpers
    from = helpers.listing_from_price_cents(listing)
    { sold_out: inventory.sold_out?, seats_left: inventory.remaining, price: from ? helpers.listing_from_price_text(listing, from) : nil }
  end
end
