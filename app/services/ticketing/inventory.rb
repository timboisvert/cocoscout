# frozen_string_literal: true

module Ticketing
  # The only code that answers "how many seats are left?" for a listing.
  #
  # A seat is taken by a sold ticket (valid or checked in), and by a reserved
  # one while its order is still holding it — wherever the ticket was sold.
  # Tickets sold on other sites (Ticket Tailor, Eventbrite) are the counts the
  # theater types on the show's page, per ticket type (TicketOutsideSale);
  # they take that type's seats here, so a show listed in two places never
  # oversells. Nothing else in the app counts tickets.
  #
  # Capacity is the sum of the tiers' seats when every tier has a count; nil
  # means no limit. A tier's own seats cap it too.
  class Inventory
    class SoldOut < StandardError; end

    # The seat counts for many listings at once (ListingStats.for): what's
    # sold and held, by ticket type and by bundle, and what other sites sold.
    Counts = Data.define(:sold, :sold_in_bundles, :held, :held_in_bundles, :outside, :blocked, :access)

    # The two kinds of place a date sold by count holds for access.
    ACCESS_PLACES = %w[wheelchair companion].freeze

    # excluding: tickets that are giving up their seats in the same breath
    # (a move to another ticket type on the same date), so they don't count
    # against the seats they're moving into.
    # counts: this listing's Counts, already read for a batch; never with
    # excluding, since the counts would include the tickets moving.
    # tiers: the listing's ticket types, when the caller already has them.
    # access: { "wheelchair" => 1, "companion" => 1 } when this is someone
    # taking places held for access: they are theirs to take.
    def initialize(listing, at: Time.current, excluding: nil, counts: nil, tiers: nil, access: nil)
      @listing = listing
      @access = access.presence
      @at = at
      @excluding = Array(excluding).map(&:to_i).presence
      @counts = counts unless @excluding
      @tiers = tiers
    end

    # { listing id => Counts } in five queries, however many listings (the
    # Home week was counting each show's seats on its own, 2026-11-02).
    def self.counts_for(listing_ids, at: Time.current)
      ids = Array(listing_ids)
      return {} if ids.empty?

      sold = Ticket.where(ticket_listing_id: ids, status: Ticket::SOLD_STATUSES)
      held = Ticket.where(ticket_listing_id: ids, status: "reserved").joins(:ticket_order).merge(TicketOrder.holding(at))
      by_listing = lambda do |grouped|
        out = Hash.new { |h, k| h[k] = {} }
        grouped.each { |(listing_id, tier_id), n| out[listing_id][tier_id] = n }
        out
      end
      sold_by_tier = by_listing.call(sold.group(:ticket_listing_id, :ticket_tier_id).count)
      sold_by_bundle = by_listing.call(sold.where.not(bundle_tier_id: nil).group(:ticket_listing_id, :bundle_tier_id).count)
      held_by_tier = by_listing.call(held.group(:ticket_listing_id, :ticket_tier_id).count)
      held_by_bundle = by_listing.call(held.where.not(bundle_tier_id: nil).group(:ticket_listing_id, :bundle_tier_id).count)
      outside = by_listing.call(TicketOutsideSale.where(ticket_listing_id: ids).group(:ticket_listing_id, :ticket_tier_id).sum(:tickets_sold))
      # A group's block (TicketQuantityHold), by type; nil is the date as a whole.
      blocked = by_listing.call(TicketQuantityHold.live.where(ticket_listing_id: ids).group(:ticket_listing_id, :ticket_tier_id).sum(:quantity))
      # Tickets that are a place held for access, by kind.
      access = by_listing.call(sold.where.not(access_place: nil).group(:ticket_listing_id, :access_place).count)
      by_listing.call(held.where.not(access_place: nil).group(:ticket_listing_id, :access_place).count).each do |listing_id, kinds|
        kinds.each { |kind, n| access[listing_id][kind] = access[listing_id][kind].to_i + n }
      end
      ids.to_h do |id|
        [ id, Counts.new(sold: sold_by_tier[id], sold_in_bundles: sold_by_bundle[id], held: held_by_tier[id],
                         held_in_bundles: held_by_bundle[id], outside: outside[id], blocked: blocked[id], access: access[id]) ]
      end
    end

    # Sold by the seat (advanced ticketing §1): counts come from the chart.
    def seated? = @listing.seated?

    def seating
      @seating ||= Seating.new(@listing, at: @at, excluding: @excluding)
    end

    # The seats on sale: the ticket types' seats added up, when every type
    # has a count; else the room's "most people allowed" (advanced ticketing
    # plan §0: the production's own counts win over the room's); else no
    # limit. A date can hold more people than its room, for comps a manager
    # issued past it (TicketListing#extra_places, TicketComps.change!).
    def capacity
      return seating.capacity if seated?

      # A bundle has no seats of its own: it uses its type's.
      tiers = active_tiers.reject(&:bundle?)
      return tiers.sum(&:quantity) if tiers.any? && tiers.all?(&:quantity)

      room = @listing.show.location_space
      room.capacity + @listing.extra_places.to_i if room&.capacity.to_i.positive?
    end

    def sold(tier: nil)
      return counted(@counts.sold, @counts.sold_in_bundles, tier) if @counts

      scope(tier).where(status: Ticket::SOLD_STATUSES).count
    end

    def held(tier: nil)
      return counted(@counts.held, @counts.held_in_bundles, tier) if @counts

      scope(tier).where(status: "reserved").joins(:ticket_order).merge(TicketOrder.holding(@at)).count
    end

    # Seats sold on other sites, by the ticket type the theater said (Tim,
    # 2026-10-06: "ten VIP on Ticket Tailor" comes off VIP's seats). For the
    # whole show, every type added up. A bundle's are its type's.
    def outside(tier: nil)
      tier = tier.base_tier if tier&.bundle?
      tier ? outside_by_tier.fetch(tier.id, 0) : outside_by_tier.values.sum
    end

    def outside_sold
      outside
    end

    def outside_by_tier
      @outside_by_tier ||= @counts&.outside || TicketOutsideSale.where(ticket_listing_id: @listing.id).group(:ticket_tier_id).sum(:tickets_sold)
    end

    # "10 on Ticket Tailor and 2 on Eventbrite", for one type or the show.
    def outside_words(tier: nil)
      outside_lines(tier: tier).to_sentence
    end

    # The same, one site a line: ["10 on Ticket Tailor", "2 on Eventbrite"].
    def outside_lines(tier: nil)
      outside_by_site(tier: tier).select { |_, n, _| n.positive? }.map { |name, n, _| "#{n} on #{name}" }
    end

    # Each other site's tickets and money, most tickets first:
    # [["HotTix", 5, 45_000], ["Ticket Tailor", 3, 2_700]].
    def outside_by_site(tier: nil)
      self.class.site_rows(outside_rows(tier).joins(:ticket_source).group("ticket_sources.name")
                                             .pluck("ticket_sources.name", Arel.sql("SUM(tickets_sold)"), Arel.sql("SUM(amount_cents)")))
    end

    # The same for many dates in one query: { listing_id => [[site, tickets, cents]] },
    # every id present (a page of shows, such as Home's week).
    def self.outside_by_site_for(listing_ids)
      rows = TicketOutsideSale.where(ticket_listing_id: listing_ids).joins(:ticket_source)
                              .group(:ticket_listing_id, "ticket_sources.name")
                              .pluck(:ticket_listing_id, "ticket_sources.name", Arel.sql("SUM(tickets_sold)"), Arel.sql("SUM(amount_cents)"))
                              .group_by(&:first)
      listing_ids.to_h { |id| [ id, site_rows(rows.fetch(id, []).map { |row| row.drop(1) }) ] }
    end

    def self.site_rows(rows)
      rows.map { |name, n, cents| [ name, n.to_i, cents.to_i ] }.reject { |_, n, cents| n.zero? && cents.zero? }
          .sort_by { |name, n, cents| [ -n, -cents, name ] }
    end

    # The money other sites took, as typed on the show's page, by site:
    # [["HotTix", 45_000], ["Ticket Tailor", 2_700]], biggest first, only
    # sites with an amount. Not CocoScout's money: never in the balance.
    def outside_amounts(tier: nil)
      outside_rows(tier).joins(:ticket_source).group("ticket_sources.name").sum(:amount_cents)
                        .select { |_, cents| cents.positive? }.sort_by { |name, cents| [ -cents, name ] }
    end

    def outside_cents(tier: nil)
      outside_rows(tier).sum(:amount_cents)
    end

    # Seats kept out of sale for someone (TicketQuantityHold: a group's
    # block). A hold on a type counts against that type; a hold on the date
    # as a whole counts against the date only.
    def blocked(tier: nil)
      tier = tier.base_tier if tier&.bundle?
      return (tier ? @counts.blocked[tier.id].to_i : @counts.blocked.values.sum) if @counts

      rows = TicketQuantityHold.live.where(ticket_listing_id: @listing.id)
      rows = rows.where(ticket_tier_id: tier.id) if tier
      rows.sum(:quantity)
    end

    def taken(tier: nil)
      sold(tier: tier) + held(tier: tier) + outside(tier: tier) + blocked(tier: tier)
    end

    # Places a date sold by count holds for wheelchair users and their
    # companions (accessibility plan §4): { "wheelchair" => 2, "companion" => 2 }.
    # A date sold by seat keeps its chart's accessible seats instead.
    def access_places
      @access_places ||= begin
        places = { "wheelchair" => @listing.access_wheelchair_places.to_i, "companion" => @listing.access_companion_places.to_i }.select { |_, n| n.positive? }
        places.any? && !seated? ? places : {}
      end
    end

    # Tickets that are one of those places, sold or in a checkout.
    def access_used(kind = nil)
      @access_used ||= @counts&.access || begin
        mine = scope(nil).where.not(access_place: nil)
        sold = mine.where(status: Ticket::SOLD_STATUSES).group(:access_place).count
        held = mine.where(status: "reserved").joins(:ticket_order).merge(TicketOrder.holding(@at)).group(:access_place).count
        sold.merge(held) { |_, a, b| a + b }
      end
      kind ? @access_used[kind].to_i : @access_used.values.sum
    end

    # Places nobody has taken yet, of one kind or both.
    def access_left(kind = nil)
      (kind ? [ kind.to_s ] : access_places.keys).sum { |k| [ access_places[k].to_i - access_used(k), 0 ].max }
    end

    # How many of them are out of general sale right now: every one still
    # free, until the rest of the date is taken or the box office lets
    # them go to everyone.
    def access_kept
      return 0 if @access || access_places.empty? || capacity.nil? || !@listing.access_seats_kept?

      left = access_left
      capacity - taken > left ? left : 0
    end

    # Seats left for the listing, or for one tier (the lesser of its own seats
    # and the room's). A bundle's are its type's. nil = unlimited.
    def remaining(tier: nil)
      tier = tier.base_tier if tier&.bundle?
      return seated_remaining(tier) if seated?

      overall = capacity && [ capacity - taken - access_kept, 0 ].max
      return overall unless tier

      own = tier.quantity && [ tier.quantity - taken(tier: tier), 0 ].max
      [ overall, own ].compact.min
    end

    # No seats left, or none left in a type anyone can buy: every type is
    # full, or marked sold out or hidden for this date (TicketTier#available?).
    def sold_out?
      return true if remaining&.zero?

      selling = active_tiers.reject(&:hidden).reject(&:bundle?).select(&:sells_online?)
      return false if selling.empty?

      open = selling.select(&:available?)
      open.empty? || open.all? { |tier| remaining(tier: tier)&.zero? }
    end

    # On a seated date, a type's seats left are the free seats in its zone
    # (and the standing room its areas have); the date's are every free seat
    # and standing place.
    def seated_remaining(tier)
      if tier
        standing = seating.standing_remaining(tier)
        free = seating.free_seats(tier).size
        tier.seated_zone? ? free + standing.to_i : standing.to_i
      else
        free = seating.seats.values.count { |s| !seating.taken?(s.id) && !seating.closed?(s.id) }
        free + @listing.effective_seat_chart.sections.standing.sum { |a| [ a.standing_capacity - seating.standing_taken([ a.id ]), 0 ].max }
      end
    end

    # Would this many of each tier fit right now? requests: { tier => quantity }.
    def fits?(requests)
      if seated?
        return requests.all? { |tier, quantity| quantity <= seated_remaining(tier.base_tier) }
      end

      wanted = requests.values.sum
      overall = remaining
      return false if overall && wanted > overall
      return false if @access&.any? { |kind, n| n.to_i > access_left(kind) }

      requests.all? do |tier, quantity|
        left = tier.quantity && [ tier.quantity - taken(tier: tier), 0 ].max
        left.nil? || quantity <= left
      end
    end

    # Lock the listing (and the tiers asked for), check they still fit, then
    # yield so the caller writes its reservation under the same lock. Two
    # buyers racing for the last seat serialize here; the loser gets SoldOut.
    # excluding: as for new, positional so a bare { tier => n } still reads
    # as the requests.
    # seats: { tier => [seat ids] } on a seated date: those exact seats must
    # be free (a lapsed hold's reserved tickets on them are voided first, so
    # the one-live-ticket-per-seat index lets the new ones in), and the rest
    # of each request is best available.
    # access: places held for access that this order takes ({ kind => n }).
    def self.reserve!(listing, requests, excluding = nil, seats: nil, access: nil)
      listing.with_lock do
        TicketTier.where(id: requests.keys.map(&:id)).order(:id).lock.load
        void_stale_holds!(listing) if listing.seated?
        if seats.present?
          wanted = seats.values.flatten.map(&:to_i).uniq
          taken = Seating.new(listing, excluding: excluding)
          gone = wanted.select { |id| taken.taken?(id) || !taken.seats.key?(id) }
          raise SoldOut if gone.any?

          seats.each do |tier, ids|
            raise SoldOut unless ids.all? { |id| tier.base_tier.sells_seat?(taken.seats[id.to_i]) }
          end
        end
        raise SoldOut unless new(listing, excluding: excluding, access: access).fits?(requests)

        yield
      end
    end

    # A checkout that ended without being paid (its hold ran out, the expiry
    # job marked it, or the buyer started over) still has reserved tickets on
    # its seats, and a seat takes one live ticket (the tickets table's own
    # index). Under the lock, those tickets let go now, so the seats sell
    # again. A payment that lands late brings them back if the seats are
    # still free (TicketOrderSettlement).
    def self.void_stale_holds!(listing)
      dead = Ticket.where(ticket_listing_id: listing.id, status: "reserved").where.not(seat_id: nil).joins(:ticket_order)
                   .where("ticket_orders.status IN ('expired', 'canceled') OR (ticket_orders.status = 'pending' AND ticket_orders.expires_at <= ?)", Time.current)
      orders = TicketOrder.where(id: dead.select(:ticket_order_id)).to_a
      return if orders.empty?

      lapsed = orders.select(&:pending?)
      lapsed.each { |order| order.ticket_purchase ? order.ticket_purchase.expire! : order.update!(status: "expired") }
      Ticket.where(ticket_order_id: orders.map(&:id), status: "reserved").update_all(status: "void", updated_at: Time.current)
      Webhooks.checkouts_expired(lapsed) if lapsed.any?
    end

    private

    def active_tiers
      @tiers ? @tiers.select(&:live?) : @listing.ticket_tiers.active.to_a
    end

    # One of the batch's counts, read the way scope(tier) filters: the whole
    # listing, one bundle's purchases, or one type's tickets.
    def counted(by_tier, by_bundle, tier)
      return by_tier.values.sum unless tier

      tier.bundle? ? by_bundle.fetch(tier.id, 0) : by_tier.fetch(tier.id, 0)
    end

    # A bundle's sales elsewhere are its type's.
    def outside_rows(tier)
      rows = TicketOutsideSale.where(ticket_listing_id: @listing.id)
      tier ? rows.where(ticket_tier_id: (tier.bundle? ? tier.base_tier : tier).id) : rows
    end

    # A bundle's tickets are its type's, remembering the bundle.
    def scope(tier)
      tickets = Ticket.where(ticket_listing_id: @listing.id)
      tickets = tickets.where.not(id: @excluding) if @excluding
      return tickets unless tier

      tier.bundle? ? tickets.where(bundle_tier_id: tier.id) : tickets.where(ticket_tier_id: tier.id)
    end
  end
end
