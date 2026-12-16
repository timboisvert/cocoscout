# frozen_string_literal: true

module Ticketing
  # Reads what a public page of many dates needs once for all of them, and
  # hands it to each listing: its seat counts, how it's seated, its pricing
  # rules, its taxes, and its location's rooms. The box office read each of
  # them again for every date, about 6,000 queries for 200 dates (Tim,
  # 2026-12-16).
  #
  # Only for a page that shows dates. The counts are as of now, so nothing
  # that reserves or sells a seat may read them (Inventory.reserve! counts
  # for itself, under its lock).
  module PageReads
    def self.load(listings)
      listings = Array(listings)
      return listings if listings.empty?

      ActiveRecord::Associations::Preloader.new(records: listings, associations: [ :organization, :ticket_tiers, { show: { location: :location_spaces } } ]).call
      ListingStats.preload_seating(listings)
      counts = Inventory.counts_for(listings.map(&:id))
      rules = price_rules(listings)
      books = listings.map(&:organization).uniq.index_with { |organization| TaxCalculator::Book.for_tickets(organization) }
      listings.each do |listing|
        listing.inventory = Inventory.new(listing, counts: counts[listing.id], tiers: listing.ticket_tiers.to_a)
        listing.price_rules = rules.fetch(listing.production_ticketing&.id, [])
        listing.tax_book = books[listing.organization]
      end
    end

    def self.price_rules(listings)
      ids = listings.filter_map { |listing| listing.production_ticketing&.id }.uniq
      TicketPriceRule.where(production_ticketing_id: ids).enabled.in_order.includes(:ticket_tier).group_by(&:production_ticketing_id)
    end
    private_class_method :price_rules
  end
end
