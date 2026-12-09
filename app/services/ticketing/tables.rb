# frozen_string_literal: true

module Ticketing
  # Tables that go to one party (Tim, 2026-12-09). A table is a row of a
  # tables section: its seats share a row label ("T8"). How its section's
  # tables sell is chosen on the chart (SeatSection#table_sale):
  #
  #   seats  seat by seat; parties may share a table. Nothing here applies.
  #   party  to one party, priced per seat, with a fewest number of people.
  #   table  the whole table for one price, whatever the party's size.
  #
  # Nothing is stored about who has a table: a table with a ticket on one of
  # its seats is that party's, and its empty seats are closed for the date
  # (Seating#free_seats leaves them out). A refund or a move to another
  # table opens it again by itself. Where the section's switch is on, the
  # closed seats of per-seat party tables open again once no whole table is
  # left in the section.
  class Tables
    Table = Data.define(:section, :label, :seats) do
      def key = "#{section.id}:#{label}"
      def size = seats.size
      def name = label.match?(/\AT\d+\z/) ? "Table #{label[1..]}" : "Table #{label}"
      def whole? = section.table_sale == "table"
      def minimum = whole? ? 1 : (section.party_minimum || 1).clamp(1, size)
      def rank = seats.map(&:best_rank).min
      def seat_ids = seats.map(&:id)
    end

    def initialize(seating)
      @seating = seating
    end

    # Every table that goes to one party, in the chart's order.
    def all
      @all ||= @seating.seats.values.select { |seat| seat.seat_section.party_tables? }
                       .group_by { |seat| [ seat.seat_section, seat.row_label ] }
                       .map { |(section, label), seats| Table.new(section: section, label: label, seats: seats.sort_by(&:number)) }
                       .sort_by { |table| [ table.section.position, table.rank ] }
    end

    def any? = all.any?

    def table_of(seat_id)
      @by_seat ||= all.flat_map { |table| table.seats.map { |seat| [ seat.id, table ] } }.to_h
      @by_seat[seat_id]
    end

    # Nobody has it and no seat at it is held.
    def open?(table) = table.seats.none? { |seat| @seating.taken?(seat.id) }

    # A party sits here.
    def reserved?(table) = table.seats.any? { |seat| @seating.tickets_by_seat.key?(seat.id) }

    # Every seat at it is held (a table held by name).
    def held?(table) = !reserved?(table) && table.seats.all? { |seat| @seating.holds_by_seat.key?(seat.id) }

    def tickets_at(table) = table.seats.filter_map { |seat| @seating.tickets_by_seat[seat.id] }

    # The empty seats at parties' tables: closed for this date.
    def closed_seat_ids
      @closed_seat_ids ||= all.group_by(&:section).each_with_object(Set.new) do |(section, tables), ids|
        next if section.table_sale == "party" && section.reopen_empty_seats && tables.none? { |table| open?(table) }

        tables.each do |table|
          next unless reserved?(table)

          table.seats.each { |seat| ids << seat.id unless @seating.taken?(seat.id) }
        end
      end
    end

    # The seats a buyer picked must seat whole parties: a table nobody has,
    # with at least its fewest number of people. A seat at someone else's
    # table is theirs unless the section opened its empty seats again.
    def check!(seat_ids)
      seat_ids.filter_map { |id| table_of(id) }.uniq.each do |table|
        picked = table.seats.count { |seat| seat_ids.include?(seat.id) }
        unless open?(table)
          next if table.seats.none? { |seat| seat_ids.include?(seat.id) && (closed_seat_ids.include?(seat.id) || @seating.taken?(seat.id)) }

          raise TicketCheckout::Error, "#{table.name} was just taken. Pick another table."
        end
        next if picked >= table.minimum

        raise TicketCheckout::Error, "#{table.name} is for #{self.class.party_words(table)}. Add people, or pick another table."
      end
    end

    # Tonight's room, table by table, for the box office: who has each
    # table, how many of them are here, a table held by name, an open one.
    def rows
      all.map do |table|
        tickets = tickets_at(table)
        hold = table.seats.filter_map { |seat| @seating.holds_by_seat[seat.id]&.ticket_seat_hold }.first
        { table: table, state: (if tickets.any? then "reserved" elsif hold then "held" else "open" end),
          parties: tickets.group_by(&:ticket_order_id).map { |order_id, list| { order_id: order_id, people: list.size, here: list.count(&:checked_in?) } },
          hold: (hold if tickets.empty?), closed: table.seats.count { |seat| closed_seat_ids.include?(seat.id) } }
      end
    end

    # "parties of 2 to 4", "a party of 4"
    def self.party_words(table)
      table.minimum == table.size ? "a party of #{table.size}" : "parties of #{table.minimum} to #{table.size}"
    end

    # The best table nobody has that fits a party and that a ticket type
    # sells: the smallest that fits, then the best placed.
    def best_for(tier, people, except: [])
      all.select { |table| !except.include?(table.key) && people.between?(table.minimum, table.size) && open?(table) && table.seats.all? { |seat| tier.sells_seat?(seat) } }
         .min_by { |table| [ table.size, table.rank ] }
    end

    # Seats for people who asked by ticket type and number, not on the map:
    # each type whose seats include party tables gets the best table that
    # fits (or, where the type also sells other seats, the best of those).
    # { tier => seat ids }; a type with no party tables is left to Best
    # available. strict: a buyer, held to each table's fewest and most; the
    # box office may seat any party anywhere.
    def seats_for(requests, strict: true, accessible: false)
      used = []
      requests.each_with_object({}) do |(tier, count), chosen|
        base = tier.base_tier
        mine = all.select { |table| table.seats.all? { |seat| base.sells_seat?(seat) } }
        next if mine.empty?

        people = count * tier.admits.to_i.clamp(1, 20)
        table = best_for(base, people, except: used)
        table ||= mine.select { |t| !used.include?(t.key) && open?(t) && t.size >= people }.min_by { |t| [ t.size, t.rank ] } unless strict
        if table
          used << table.key
          chosen[tier] = table.seats.first(people).map(&:id)
          next
        end
        elsewhere = BestAvailable.pick(@seating.listing, base, people, seating: @seating, accessible: accessible, except: mine.flat_map(&:seat_ids))
        if elsewhere
          chosen[tier] = elsewhere.seats.map(&:id)
        elsif strict
          sizes = mine.select { |t| open?(t) }
          raise TicketCheckout::Error, "Every #{tier.name} table is taken." if sizes.empty?

          raise TicketCheckout::Error, "No #{tier.name} table that is open fits a party of #{people}. #{tier.name} tables seat #{sizes.map(&:minimum).min} to #{sizes.map(&:size).max}; a bigger party picks its tables on the map."
        end
      end
    end

    # A free seat at a table where this order already sits: the next person
    # of a party joins its table (tickets are seated one at a time).
    def next_seat(tier, order_id)
      return nil unless order_id

      all.each do |table|
        next unless tickets_at(table).any? { |ticket| ticket.ticket_order_id == order_id }

        seat = table.seats.find { |s| !@seating.taken?(s.id) && tier.sells_seat?(s) }
        return seat if seat
      end
      nil
    end

    # The price each ticket of a type pays for the seats waiting in the seat
    # plan at whole-price tables, in the order its tickets will take them: a
    # party shares its table's one price. Moves those seats to the front of
    # the plan, so the first tickets made are the ones seated there. [] when
    # the type has no such seats waiting (every ticket at the type's price).
    def self.whole_table_shares(tier, price_cents)
      plan = SeatPlan.current
      return [] if plan.nil? || plan[:seats].empty? || plan[:upgrade] || tier.bundle?

      base = tier.base_tier
      seats = Seat.where(id: plan[:seats]).includes(:seat_section).select { |seat| seat.seat_section.table_sale == "table" && seat.seat_section.tables? && base.sells_seat?(seat) }
      return [] if seats.empty?

      parties = seats.group_by { |seat| [ seat.seat_section_id, seat.row_label ] }
      ids = parties.values.flatten.map(&:id)
      plan[:seats] = ids + (plan[:seats] - ids)
      parties.flat_map do |(section_id, label), party|
        # Someone joining a party at its table: the table is already paid for.
        paid = Ticket.where(ticket_listing_id: tier.ticket_listing_id, status: Ticket::SOLD_STATUSES)
                     .where(seat_id: Seat.where(seat_section_id: section_id, row_label: label).select(:id)).exists?
        paid ? Array.new(party.size, 0) : TicketTier.split(price_cents, party.size)
      end
    end
  end
end
