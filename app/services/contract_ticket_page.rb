# frozen_string_literal: true

# An organization's dates under contract with other organizations, on its
# own ticket page (Newsletters, step 2; Tim, 2026-12-06: "Give contractors a
# public facing ticket box office page for their contracted shows if they
# don't have their own box office. Add contracted stuff to their box office
# page if they have one already.").
#
# The page is the organization's TicketingProfile: its address, welcome line,
# wide image, and colors. With no box office of its own (profile not enabled)
# the page is only this: a card per show under a live contract, each date
# with a button to the seller's page for it. With a box office, the same
# dates join its own in the lists it already has. Either way the page sells
# nothing of the seller's: money, fees, the door, and refunds stay the
# seller's, and a contract still never opens a box office.
#
# What is listed: every coming date under a live contract connected to this
# organization that its seller shows the public (TicketLink, public: the
# same answer every other page gives). A date sold somewhere else is listed
# with a button to that link. A date leaves when it has passed, is canceled,
# its seller takes it off sale, or its contract ends.
#
# The organization's switch (ticketing_profiles.contract_dates) and its tick
# per show (contract_dates_left_off, by contract) take dates off its own
# page and touch nothing of the seller's.
class ContractTicketPage
  # A buyer who came from the page: the campaign its links carry, kept on
  # the order the way an email's is (TicketCheckout.utm_for).
  CAMPAIGN = /\Atp-(\d+)\z/

  # A show's card on the page lists this many of its next dates; the rest
  # open under "More dates".
  DATES_SHOWN = 4

  Card = Struct.new(:contract, :seller, :name, :tagline, :poster, :place, :sold_line, :rows, keyword_init: true)
  # at: the date in the time of the place it plays. listing: the seller's,
  # when it sells on CocoScout. url: where the button leads.
  Row = Struct.new(:show, :at, :listing, :url, :elsewhere, keyword_init: true) do
    def cocoscout? = listing.present?
  end
  # One show the settings can leave off: a tick per contract.
  Choice = Struct.new(:contract, :name, :seller, :shown, keyword_init: true)

  class << self
    def campaign_key(organization) = "tp-#{organization.id}"

    # The organization a campaign names, or nil.
    def organization_for(campaign)
      id = campaign.to_s[CAMPAIGN, 1]
      id && Organization.find_by(id: id)
    end

    # The connections that make an organization the contractor's own. A
    # contract for a course isn't one of these: a course has registrations,
    # not tickets, and lives in Courses (CoursesWithYou).
    def connections(organization)
      ContractConnection.connected.where(linked_organization_id: organization.id)
                        .where.not(contract_id: CourseOffering.where.not(contract_id: nil).select(:contract_id))
    end

    # Whether an organization has a page of this kind at all: a contract has
    # been connected to it. The page, its address, and its followers stay
    # when the contracts end.
    def page?(organization)
      organization.present? && connections(organization).exists?
    end

    # The page's address, made the first time (TicketingProfile.for makes
    # the profile, with an address from the organization's name).
    def profile!(organization)
      TicketingProfile.for(organization)
    end

    # Live contracts connected to the organization, each with its
    # connection, soonest connected first.
    def live(organization)
      connections(organization).includes(:linked_production, contract: %i[organization production contractor]).order(:answered_at, :id)
                               .select { |connection| connection.contract&.status_active? && connection.contract.production_id.present? }
    end

    # The shows the settings list, each with whether it is on the page.
    def choices(profile)
      left_off = Array(profile.contract_dates_left_off).map(&:to_i)
      live(profile.organization).map do |connection|
        contract = connection.contract
        Choice.new(contract: contract, name: name_for(connection), seller: contract.organization, shown: left_off.exclude?(contract.id))
      end
    end

    # The connections whose dates the page lists: the switch on, and the
    # show not left off.
    def shown(profile)
      return [] unless profile&.contract_dates

      left_off = Array(profile.contract_dates_left_off).map(&:to_i)
      live(profile.organization).reject { |connection| left_off.include?(connection.contract_id) }
    end

    # The page with no box office: a card per show, soonest first. A show
    # with no coming date the public can see has no card.
    def cards(profile, url_for_listing:)
      shown(profile).filter_map { |connection| card(connection, profile.organization, url_for_listing) }
                    .sort_by { |card| card.rows.first.show.date_and_time }
    end

    # The same dates for a box office page that exists: the sellers'
    # listings, to sit among the organization's own. Only dates sold on
    # CocoScout have a listing to show.
    def listings(profile)
      shown(profile).flat_map { |connection| public_listings(connection.contract) }.uniq.sort_by { |listing| listing.show.date_and_time }
    end

    # Whether a production of a seller's is on an organization's page: the
    # line back from the seller's page ("More from ...") shows only then.
    def lists?(organization, production)
      profile = organization&.ticketing_profile
      return false unless profile && production

      shown(profile).any? { |connection| connection.contract.production_id == production.id }
    end

    # ---- Sold from the page ------------------------------------------------

    # Tickets sold to buyers who came from the organization's page.
    # listing_ids: only those dates. since: only orders paid from then.
    def tickets_sold_from(organization, listing_ids: nil, since: nil)
      orders = TicketOrder.where(status: "paid").where("ticket_orders.utm ->> 'campaign' = ?", campaign_key(organization))
      orders = orders.where(ticket_listing_id: listing_ids) if listing_ids
      orders = orders.where(paid_at: since..) if since
      Ticket.joins(:ticket_order).merge(orders).where(status: Ticket::SOLD_STATUSES).count
    end

    # "6 of these 41 tickets were sold from your page.", or nil while none
    # were: a small line for the producer, never a nought.
    def sold_words(organization, listing_ids)
      ids = Array(listing_ids)
      return nil if ids.empty?

      from_page = tickets_sold_from(organization, listing_ids: ids)
      return nil if from_page.zero?

      all = Ticket.joins(:ticket_order).where(status: Ticket::SOLD_STATUSES)
                  .where(ticket_orders: { status: "paid", ticket_listing_id: ids }).where.not(ticket_orders: { channel: "comp" }).count
      all = [ all, from_page ].max
      return "The 1 ticket sold was sold from your page." if all == 1
      return "All #{delimited(all)} of these tickets were sold from your page." if from_page == all

      "#{delimited(from_page)} of these #{delimited(all)} tickets #{from_page == 1 ? 'was' : 'were'} sold from your page."
    end

    private

    def card(connection, organization, url_for_listing)
      contract = connection.contract
      seller = contract.organization
      zone = Time.find_zone(seller.time_zone.presence) || Time.zone
      rows = rows_for(contract, zone, url_for_listing)
      return nil if rows.empty?

      production = contract.production
      mine = connection.linked_production
      place = rows.filter_map { |row| row.show.location&.name }.tally.max_by { |_, count| count }&.first
      Card.new(contract: contract, seller: seller, name: name_for(connection),
               tagline: mine&.tagline.presence || production.tagline.presence,
               poster: [ mine, production ].compact.filter_map { |one| one.safe_poster_variant(:small) }.first,
               place: place,
               sold_line: rows.any?(&:cocoscout?) ? "Tickets from #{seller.name}" : "Tickets at another site",
               rows: rows)
    end

    def name_for(connection)
      connection.linked_production&.name.presence || connection.contract.production&.name.presence || connection.contract.production_name
    end

    # A contract's coming dates as the public can get tickets for them.
    def rows_for(contract, zone, url_for_listing)
      shows = coming_shows(contract).includes(:production, :location, :location_space, ticket_listing: :ticket_tiers).to_a
      profile = contract.organization.ticketing_profile
      shows.filter_map do |show|
        link = TicketLink.for(show, public: true, profile: profile)
        at = show.date_and_time.in_time_zone(zone)
        if link.cocoscout? && TicketsController::PUBLIC_STATUSES.include?(show.ticket_listing.status)
          Row.new(show: show, at: at, listing: show.ticket_listing, url: url_for_listing.call(show.ticket_listing))
        elsif link.outside?
          Row.new(show: show, at: at, url: link.url, elsewhere: true)
        end
      end
    end

    def public_listings(contract)
      seller = contract.organization
      return [] unless seller.ticketing_profile&.enabled?

      seller.ticket_listings.where(status: TicketsController::PUBLIC_STATUSES, show_id: coming_shows(contract).select(:id))
            .includes(:ticket_tiers, :organization, production: :production_ticketing, show: %i[location location_space])
            .joins(:show).order("shows.date_and_time").to_a
    end

    def coming_shows(contract)
      LinkedDates.contract_shows(contract).where(canceled: false).where("shows.date_and_time >= ?", Time.current)
    end

    def delimited(number) = ActiveSupport::NumberHelper.number_to_delimited(number)
  end
end
