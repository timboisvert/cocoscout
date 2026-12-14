# frozen_string_literal: true

module Ticketing
  # What the ticket sitemap lists for one organization that sells tickets
  # (the 1.7 plan's §1, Google, step 2): its box office page, the ticket page
  # of each production with a date coming up, and each date's own page.
  # Search engines found dates only by crawling the box office page.
  #
  # A date is listed while it's coming up and public: on sale or about to
  # be, paused, or closed online (what the box office page lists), and a
  # canceled one, whose page stays up and says so. A past date leaves the
  # sitemap. Never a draft, and never embed, order, checkout, or door pages.
  class Sitemap
    # kind: :box_office, :production, or :date; record: the TicketingProfile,
    # the Production, or the TicketListing.
    Row = Data.define(:kind, :record, :lastmod)

    # The organizations that sell tickets: every box office that's enabled.
    def self.profiles
      TicketingProfile.where(enabled: true).order(:slug)
    end

    # The dates listed, among these: coming up, and either what the box
    # office page lists or canceled.
    #
    # Nothing records whether a canceled date was ever on sale, and a draft
    # canceled with its show was never announced, so a canceled date is
    # listed only when it has an order (it was on sale to someone).
    def self.dates(listings, at: Time.current)
      upcoming = listings.joins(:show).where("shows.date_and_time >= ?", at)
      on_the_page = upcoming.where(status: TicketsController::PUBLIC_STATUSES, shows: { canceled: false })
      canceled = upcoming.where.not(status: "draft")
                         .where("shows.canceled = ? OR ticket_listings.status = ?", true, "canceled")
                         .where(TicketOrder.where("ticket_orders.ticket_listing_id = ticket_listings.id").arel.exists)
      on_the_page.or(canceled)
    end

    # { organization id => when anything in its sitemap last changed }, for
    # the index, in one query however many organizations there are.
    def self.lastmods(profiles, at: Time.current)
      changed = dates(TicketListing.where(organization_id: profiles.map(&:organization_id)), at: at)
                .left_joins(:ticket_tiers).group("ticket_listings.organization_id")
                .maximum(Arel.sql("GREATEST(ticket_listings.updated_at, shows.updated_at, COALESCE(ticket_tiers.updated_at, ticket_listings.updated_at))"))
      profiles.to_h { |profile| [ profile.organization_id, [ profile.updated_at, changed[profile.organization_id] ].compact.max ] }
    end

    def initialize(profile, at: Time.current)
      @profile = profile
      @at = at
    end

    # The box office page first, then each production's page, then each
    # date's, soonest first.
    def rows
      @rows ||= begin
        dates = listings.map { |listing| Row.new(kind: :date, record: listing, lastmod: date_lastmod(listing)) }
        on_sale = dates.reject { |row| canceled?(row.record) }
        productions = on_sale.group_by { |row| row.record.production }.filter_map do |production, its_dates|
          next if production.ticket_page_key.blank?

          Row.new(kind: :production, record: production,
                  lastmod: [ production.production_ticketing&.updated_at, *its_dates.map(&:lastmod) ].compact.max)
        end
        box_office = Row.new(kind: :box_office, record: @profile, lastmod: [ @profile.updated_at, *dates.map(&:lastmod) ].max)
        [ box_office, *productions, *dates ]
      end
    end

    private

    def listings
      self.class.dates(@profile.organization.ticket_listings, at: @at)
          .includes(:ticket_tiers, :show, production: :production_ticketing).order("shows.date_and_time", :id).to_a
    end

    def canceled?(listing)
      listing.show.canceled || listing.status == "canceled"
    end

    # A date's page changes with the date, its show (when and where, its
    # words and picture), and its ticket types (prices and what's offered).
    def date_lastmod(listing)
      [ listing.updated_at, listing.show.updated_at, *listing.ticket_tiers.map(&:updated_at) ].max
    end
  end
end
