# frozen_string_literal: true

module Ticketing
  # The seats on one date (advanced ticketing plan §1): which are free, which
  # are sold, held or killed, and which ticket type sells each one. Inventory
  # asks it for counts; the buyer's and the manager's maps ask it for the
  # picture (payload). One query each for tickets and holds, so a 2,000-seat
  # room is cheap.
  class Seating
    attr_reader :listing, :chart

    # Seats picked on a date's map by the box office: the ids that are on
    # this date's chart, and the same ids by the ticket type that owns each
    # (nil for a seat nobody sells).
    def self.picked_by_tier(listing, seat_ids)
      ids = Array(seat_ids).map(&:to_i).reject(&:zero?).uniq
      return [ [], {} ] if ids.empty?

      tiers = listing.ticket_tiers.active.reject(&:bundle?)
      seats = Seat.joins(:seat_section).where(seat_sections: { seat_chart_id: listing.effective_seat_chart&.id }, id: ids).index_by(&:id)
      ids = ids.select { |id| seats.key?(id) }
      [ ids, ids.group_by { |id| ZoneMap.owner(tiers, seats[id]) } ]
    end

    def initialize(listing, at: Time.current, excluding: nil)
      @listing = listing
      @chart = listing.effective_seat_chart
      @at = at
      @excluding = Array(excluding).map(&:to_i).presence
    end

    def seated? = @chart.present? && listing.effective_seating_mode != "general"

    # Live seats, by id, with their section loaded.
    def seats
      @seats ||= @chart.seats.live.includes(:seat_section).index_by(&:id)
    end

    # seat id => the ticket on it (sold, or reserved on a hold still ticking).
    def tickets_by_seat
      @tickets_by_seat ||= begin
        rows = Ticket.where(ticket_listing_id: listing.id).where.not(seat_id: nil)
                     .where("tickets.status IN (?) OR (tickets.status = 'reserved' AND ticket_orders.status = 'pending' AND ticket_orders.expires_at > ?)", Ticket::SOLD_STATUSES, @at)
                     .joins(:ticket_order)
        rows = rows.where.not(id: @excluding) if @excluding
        rows.index_by(&:seat_id)
      end
    end

    # seat id => the hold keeping it off sale.
    def holds_by_seat
      @holds_by_seat ||= TicketSeatHoldSeat.joins(:ticket_seat_hold).merge(TicketSeatHold.live(@at)).merge(TicketSeatHoldSeat.keeping(@at))
                                           .where(ticket_listing_id: listing.id)
                                           .includes(:ticket_seat_hold).index_by(&:seat_id)
    end

    def taken?(seat_id) = tickets_by_seat.key?(seat_id) || holds_by_seat.key?(seat_id)

    # The tables that go to one party (Ticketing::Tables).
    def tables = @tables ||= Tables.new(self)

    # An empty seat at a party's table: nobody's, and not for sale tonight.
    def closed?(seat_id) = tables.closed_seat_ids.include?(seat_id)

    # The live seats a ticket type sells, free right now, best first.
    def free_seats(tier)
      seats.values.select { |s| tier.sells_seat?(s) && !taken?(s.id) && !closed?(s.id) }.sort_by(&:best_rank)
    end

    # Seats in the type's zone, free or not (its size is the zone's capacity).
    def zone_seats(tier)
      seats.values.select { |s| tier.sells_seat?(s) }
    end

    # Standing room a type sells: the areas' capacity less the tickets on them.
    def standing_remaining(tier)
      areas = tier.zone_sections.select(&:standing?)
      return nil if areas.empty?

      areas.sum(&:standing_capacity) - standing_taken(areas.map(&:id))
    end

    def standing_taken(section_ids)
      rows = Ticket.where(ticket_listing_id: listing.id, seat_section_id: section_ids, seat_id: nil).joins(:ticket_order)
                   .where("tickets.status IN (?) OR (tickets.status = 'reserved' AND ticket_orders.status = 'pending' AND ticket_orders.expires_at > ?)", Ticket::SOLD_STATUSES, @at)
      rows = rows.where.not(id: @excluding) if @excluding
      rows.count
    end

    # Every seat and area the chart has, for sale here: capacity.
    def capacity
      seats.size + @chart.standing_capacity
    end

    # The whole picture for a map: sections with their seats, each seat's
    # status (free / sold / held / killed) and the type that owns it (its
    # price zone; ZoneMap.owner), and the types with their prices and colors.
    # A section whose seats all have one owner carries it too, as a standing
    # area does. own: ticket ids to show as "yours" (a buyer's own hold, a
    # manager's selected order).
    def payload(tiers: nil, own: [])
      tiers ||= listing.ticket_tiers.active.reject(&:bundle?)
      tiers = tiers.sort_by { |t| [ t.position, t.id ] }
      colors = ZoneMap.colors(tiers)
      owning = tiers.reject(&:lower_price?)
      prices = tiers.to_h { |t| [ t.id, TicketPricing.all_in_price_cents(listing, t) ] }
      own = own.to_set
      {
        width: @chart.width, height: @chart.height,
        labels: ChartPayload.labels(@chart),
        access_kept: listing.access_seats_kept?,
        tiers: tiers.map { |t| { id: t.id, name: t.name, price_cents: prices[t.id], color: colors[t.id], lower_price: t.lower_price?, pwyc: t.pay_what_you_can? }.merge(table_prices(t)) },
        sections: @chart.sections.map do |section|
          seats = section.standing? ? [] : section.seats.map { |seat| seat_payload(seat, own, ZoneMap.owner(owning, seat) || ZoneMap.owner(tiers, seat)) }
          tier = if section.standing?
            owning.find { |t| t.zone_cover.key?(section.id) } || tiers.find { |t| t.zone_cover.key?(section.id) }
          else
            ids = seats.reject { |seat| seat[:status] == "killed" }.map { |seat| seat[:tier_id] }.uniq
            ids.size == 1 ? tiers.find { |t| t.id == ids.first } : nil
          end
          ChartPayload.section_shape(section).merge(
            tier_id: tier&.id, tier_name: tier&.name, price_cents: tier && prices[tier.id],
            standing_remaining: (section.standing? ? section.standing_capacity - standing_taken([ section.id ]) : nil),
            seats: seats
          )
        end
      }
    end

    # A type that sells tables to one party says how its price reads ("per
    # seat" or "per table"), and for whole-price tables what a party of each
    # size pays all in (the table's one price, with each ticket's fee).
    def table_prices(tier)
      mine = tables.all.select { |table| table.seats.all? { |seat| tier.sells_seat?(seat) } }
      return {} if mine.empty? || tier.lower_price?

      whole = mine.select(&:whole?)
      return { per: "seat" } if whole.empty?

      { per: "table", table_totals: (1..whole.map(&:size).max).to_h { |people| [ people, TicketPricing.all_in_table_cents(listing, tier, people) ] } }
    end

    def seat_payload(seat, own, tier = nil)
      ticket = tickets_by_seat[seat.id]
      hold = holds_by_seat[seat.id]
      status = if seat.killed then "killed"
      elsif ticket && own.include?(ticket.id) then "mine"
      elsif ticket then "sold"
      elsif hold then "held"
      elsif closed?(seat.id) then "closed"
      else "free"
      end
      { id: seat.id, label: seat.label, row: seat.row_label, number: seat.number, x: seat.x, y: seat.y, kind: seat.kind, status: status, note: seat.note, tier_id: tier&.id,
        rank: seat.best_rank,
        hold: hold && { id: hold.ticket_seat_hold_id, name: hold.ticket_seat_hold.name, kind: hold.ticket_seat_hold.kind },
        ticket_id: ticket&.id, order_id: ticket&.ticket_order_id }
    end
  end
end
