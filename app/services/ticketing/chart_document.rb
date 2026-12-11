# frozen_string_literal: true

module Ticketing
  # A seat chart as one document, for the designer (seat charts plan, Part
  # 1): everything on the chart, each thing named by a key the browser can
  # make itself. The designer keeps the document, changes it, and sends the
  # whole of it back; `apply!` checks it and stores it.
  #
  # The rules that protect tickets live here, not in the browser:
  # - A seat that was ever on a ticket keeps its row and number, and is
  #   never deleted: a document that leaves it out marks it not for sale.
  # - A section with tickets on it cannot be removed.
  # - A renamed row or table takes the prices painted on it along
  #   (ticket_tier_zones.row_labels, ticket_sets.zone_map).
  # - Two people saving the same chart: the second is refused (Stale).
  class ChartDocument
    class Invalid < StandardError; end
    class Stale < StandardError; end

    PLACE = (-2_000.0..20_000.0)
    SIZE = (0.0..6_000.0)
    MOST_SEATS = 6_000
    MOST_SECTIONS = 80
    MOST_LABELS = 120
    ROW = /\A[A-Za-z0-9]{1,12}\z/
    UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

    def self.for(chart)
      chart.sections.reset
      chart.labels.reset
      sections = chart.sections.includes(:seats, :tables).to_a
      ids = sections.map(&:id)
      ticketed_sections = Ticket.where(seat_section_id: ids).distinct.pluck(:seat_section_id).to_set
      ticketed_seats = Ticket.where(seat_id: sections.flat_map { |section| section.seats.map(&:id) }).distinct.pluck(:seat_id).to_set
      priced = TicketTierZone.where(seat_section_id: ids).distinct.pluck(:seat_section_id).to_set
      {
        id: chart.id, name: chart.name, room: chart.room.known_as, lock_version: chart.lock_version,
        width: chart.width, height: chart.height, summary: chart.summary,
        checks: chart.room_checks.map { |fine, words| { fine: fine, words: words } },
        labels: chart.labels.map { |label| label_part(label) },
        sections: sections.map { |section| section_part(section, ticketed_sections, ticketed_seats, priced) }
      }
    end

    def self.label_part(label)
      { key: label.key, kind: label.kind, text: label.text, x: label.x, y: label.y, width: label.width, height: label.height,
        rotation: label.rotation, shape: label.shape }
    end

    def self.section_part(section, ticketed_sections, ticketed_seats, priced)
      {
        key: section.key, name: section.name, kind: section.kind, position: section.position,
        x: section.x, y: section.y, width: section.width, height: section.height, rotation: section.rotation,
        best_order: section.best_order, standing_capacity: section.standing_capacity,
        table_shape: section.table_shape, table_sides: (section.tables? ? section.seat_sides : []), tables_per_row: section.tables_per_row,
        table_sale: section.table_sale, party_minimum: section.party_minimum, reopen_empty_seats: section.reopen_empty_seats,
        arrangement: section.arrangement, numbering: section.numbering, locked: ticketed_sections.include?(section.id), priced: priced.include?(section.id),
        tables: section.tables.sort_by { |table| [ table.label.length, table.label ] }.map do |table|
          { key: table.key, label: table.label, x: table.x, y: table.y, width: table.width, height: table.height,
            shape: table.shape, rotation: table.rotation, sides: table.sides.to_s.split, hand: table.hand }
        end,
        seats: section.rows.flat_map { |_, row| row }.map do |seat|
          { key: seat.key, row: seat.row_label, number: seat.number, x: seat.x, y: seat.y, kind: seat.kind,
            killed: seat.killed, note: seat.note, hand: seat.hand, sold: ticketed_seats.include?(seat.id) }
        end
      }
    end

    # A new chart with everything `source` has: each seat where it is and
    # marked as it is, the tables, the stage, the seat order. It is for the
    # same room unless another is given (a black box set up four ways is four
    # charts of one room). Prices are not copied, and nothing sells on it.
    # Every key is made anew, and what points at one (rows set out around a
    # stage) points at the copy's.
    def self.copy!(source, name:, room: source.location_space)
      keys = {}
      document = JSON.parse(self.for(source).to_json.gsub(/\h{8}-\h{4}-\h{4}-\h{4}-\h{12}/) { |key| keys[key] ||= SecureRandom.uuid })
      SeatChart.transaction do
        twin = source.organization.seat_charts.create!(location_space: room, name: name.to_s.squish.first(80).presence || source.copy_name)
        apply!(twin, document.merge("lock_version" => twin.lock_version, "name" => twin.name))
      end
    end

    # Store a document the designer sent. Returns the chart, reloaded.
    def self.apply!(chart, document)
      new(chart, document).apply!
    end

    def initialize(chart, document)
      @chart = chart
      @document = document.is_a?(Hash) ? document.deep_stringify_keys : nil
    end

    def apply!
      raise Invalid, "The chart did not arrive whole. Reload the page and try again." unless @document

      @chart.with_lock do
        raise Stale, "This chart was changed somewhere else." unless @document["lock_version"].to_i == @chart.lock_version

        parts = list("sections", MOST_SECTIONS)
        raise Invalid, "A chart can have up to #{MOST_SEATS} seats." if parts.sum { |part| Array(part["seats"]).size } > MOST_SEATS

        @now = Time.current
        labels!
        sections!(parts)
        name = @document["name"].to_s.squish.first(80)
        @chart.update!(designed_at: @now, name: name.presence || @chart.name)
      end
      @chart.sections.reset
      @chart.labels.reset
      @chart.rerank!
      @chart.reload
    end

    private

    def list(name, most)
      parts = @document[name]
      raise Invalid, "The chart did not arrive whole. Reload the page and try again." unless parts.is_a?(Array) && parts.all?(Hash)
      raise Invalid, "That is more than a chart can hold." if parts.size > most
      raise Invalid, "The chart did not arrive whole. Reload the page and try again." unless parts.map { |part| key(part) }.uniq.size == parts.size

      parts
    end

    def key(part)
      value = part["key"].to_s.downcase
      raise Invalid, "The chart did not arrive whole. Reload the page and try again." unless value.match?(UUID)

      value
    end

    def number(value, range)
      float = Float(value, exception: false)
      raise Invalid, "Something on the chart has no place. Reload the page and try again." unless float&.finite?

      float.clamp(range).round(3)
    end

    def turn(value) = number(value || 0, -3_600.0..3_600.0) % 360

    # ---- Labels ----

    def labels!
      parts = list("labels", MOST_LABELS)
      have = @chart.labels.index_by(&:key)
      parts.each do |part|
        label = have.delete(key(part)) || @chart.labels.build(key: key(part))
        kind = part["kind"].to_s
        raise Invalid, "That kind of label can't be added." unless kind.in?(SeatChartLabel::KINDS)

        label.assign_attributes(kind: kind, text: part["text"].to_s.squish.first(30), x: number(part["x"], PLACE), y: number(part["y"], PLACE),
                                width: number(part["width"], SIZE).clamp(10, SIZE.end), height: number(part["height"], SIZE).clamp(10, SIZE.end),
                                rotation: turn(part["rotation"]), shape: part["shape"].to_s.presence_in(SeatChartLabel::SHAPES))
        label.save! if label.changed?
      end
      have.each_value(&:destroy!)
    end

    # ---- Sections ----

    def sections!(parts)
      have = @chart.sections.includes(:seats, :tables).index_by(&:key)
      gone = have.except(*parts.map { |part| key(part) }).values
      ticketed = Ticket.where(seat_section_id: gone.map(&:id)).distinct.pluck(:seat_section_id)
      if ticketed.any?
        names = gone.select { |section| section.id.in?(ticketed) }.map(&:name)
        raise Invalid, "#{names.to_sentence} #{names.one? ? 'has' : 'have'} tickets sold, so #{names.one? ? 'it' : 'they'} can't be removed."
      end
      gone.each(&:destroy!)

      parts.each_with_index do |part, index|
        section = have[key(part)] || @chart.sections.build(key: key(part), kind: part["kind"].to_s)
        raise Invalid, "#{section.name} can't change from #{section.kind_label.downcase}." if section.persisted? && part["kind"].to_s != section.kind

        section!(section, part, index)
      end
    end

    def section!(section, part, index)
      raise Invalid, "That can't be added to a chart." unless section.kind.in?(SeatSection::KINDS)

      section.assign_attributes(
        name: part["name"].to_s.squish.first(60), position: index + 1,
        x: number(part["x"], PLACE), y: number(part["y"], PLACE), width: number(part["width"], SIZE), height: number(part["height"], SIZE),
        rotation: turn(part["rotation"]),
        best_order: part["best_order"].to_s.in?(SeatSection::BEST_ORDERS) ? part["best_order"].to_s : section.best_order,
        arrangement: part["arrangement"].is_a?(Hash) && part["arrangement"].to_json.bytesize < 4_000 ? part["arrangement"] : section.arrangement
      )
      front = part.dig("numbering", "front") if part["numbering"].is_a?(Hash)
      section.numbering = front.is_a?(Array) && front.size <= 80 && front.all? { |row| row.to_s.match?(ROW) } ? { "front" => front.map(&:to_s) } : {} if part.key?("numbering")
      section.standing_capacity = part["standing_capacity"].to_i.clamp(0, 20_000) if section.standing?
      if section.tables?
        section.table_shape = part["table_shape"].to_s if part["table_shape"].to_s.in?(SeatSection::TABLE_SHAPES)
        section.seat_sides = part["table_sides"] if part.key?("table_sides")
        section.tables_per_row = part["tables_per_row"].to_i.clamp(1, 12) if part.key?("tables_per_row")
        section.table_sale = part["table_sale"].to_s if part["table_sale"].to_s.in?(SeatSection::TABLE_SALES)
        # Never more people than its largest table seats.
        largest = Array(part["seats"]).group_by { |seat| seat["row"].to_s }.values.map(&:size).max || 60
        section.party_minimum = part["party_minimum"].presence&.to_i&.clamp(1, largest.clamp(1, 60)) if part.key?("party_minimum")
        section.reopen_empty_seats = ActiveModel::Type::Boolean.new.cast(part["reopen_empty_seats"]) || false if part.key?("reopen_empty_seats")
      end
      raise Invalid, section.errors.full_messages.to_sentence unless section.valid?

      section.save! if section.changed?
      return if section.standing?

      whole = part["seats"].is_a?(Array) && (!section.tables? || part["tables"].is_a?(Array))
      raise Invalid, "The chart did not arrive whole. Reload the page and try again." unless whole

      seats!(section, part["seats"])
      tables!(section, part["tables"]) if section.tables?
    end

    # ---- Seats ----

    def seats!(section, parts)
      raise Invalid, "The chart did not arrive whole. Reload the page and try again." unless parts.all?(Hash) && parts.map { |part| key(part) }.uniq.size == parts.size

      have = section.seats.to_a.index_by(&:key)
      ticketed = have.empty? ? Set.new : Ticket.where(seat_id: have.values.map(&:id)).distinct.pluck(:seat_id).to_set
      wanted = parts.map { |part| seat_values(section, part, have[key(part)], ticketed) }
      keys = wanted.map { |values| values[:key] }.to_set
      left_out = have.values.reject { |seat| keys.include?(seat.key) }
      kept, dropped = left_out.partition { |seat| ticketed.include?(seat.id) }

      names = wanted.map { |values| [ values[:row_label], values[:number] ] } + kept.map { |seat| [ seat.row_label, seat.number ] }
      twice = names.tally.find { |_, count| count > 1 }&.first
      raise Invalid, "#{section.name} has two seats named #{twice.join(' ')}." if twice

      renames = renamed_rows(have, wanted)
      Seat.where(id: dropped.map(&:id)).destroy_all if dropped.any?
      Seat.where(id: kept.map(&:id)).update_all(killed: true, updated_at: @now) if kept.any?

      fresh, changed = wanted.partition { |values| values[:id].nil? }
      changed = changed.select { |values| differs?(have[values[:key]], values) }
      moving = changed.select { |values| [ have[values[:key]].row_label, have[values[:key]].number ] != [ values[:row_label], values[:number] ] }
      # Out of the way first, so two seats can trade names.
      Seat.where(id: moving.map { |values| values[:id] }).update_all("number = -id") if moving.any?
      Seat.upsert_all(changed.map { |values| values.merge(updated_at: @now) }, unique_by: :id, record_timestamps: false) if changed.any?
      Seat.insert_all!(fresh.map { |values| values.except(:id).merge(created_at: @now, updated_at: @now) }) if fresh.any?
      section.seats.reset
      rename_prices!(section, renames) if renames.any?
    end

    def seat_values(section, part, seat, ticketed)
      row = part["row"].to_s.strip
      number = Integer(part["number"], exception: false)
      raise Invalid, "A row or table in #{section.name} needs a name of letters and numbers, up to 12." unless row.match?(ROW)
      raise Invalid, "A seat in #{section.name} needs a number from 1 to 9,999." unless number&.between?(1, 9_999)
      if seat && ticketed.include?(seat.id) && [ seat.row_label, seat.number ] != [ row, number ]
        raise Invalid, "#{section.name} #{seat.label} is on a ticket, so it keeps its row and number."
      end

      kind = part["kind"].to_s.in?(Seat::KINDS) ? part["kind"].to_s : "standard"
      { id: seat&.id, seat_section_id: section.id, key: key(part), row_label: row, number: number, label: "#{row} #{number}",
        x: number(part["x"], PLACE), y: number(part["y"], PLACE), kind: kind,
        killed: ActiveModel::Type::Boolean.new.cast(part["killed"]) || false, note: part["note"].to_s.squish.first(120).presence,
        hand: ActiveModel::Type::Boolean.new.cast(part["hand"]) || false, best_rank: seat&.best_rank || 0, created_at: seat&.created_at || @now }
    end

    def differs?(seat, values)
      %i[row_label number x y kind killed note hand].any? { |name| seat.public_send(name) != values[name] }
    end

    # { old row => new row } for each row whose seats all took one new name.
    def renamed_rows(have, wanted)
      moves = Hash.new { |hash, old| hash[old] = Set.new }
      wanted.each { |values| (seat = have[values[:key]]) && moves[seat.row_label] << values[:row_label] }
      moves.filter_map { |old, rows| [ old, rows.first ] if rows.one? && rows.first != old }.to_h
    end

    # The prices painted on a row go with it to its new name: on every
    # ticket type's zone, and on the ticket sets saved for this chart.
    def rename_prices!(section, renames)
      TicketTierZone.where(seat_section_id: section.id).where.not(row_labels: []).find_each do |zone|
        rows = zone.row_labels.map { |row| renames.fetch(row, row) }.uniq
        zone.update_columns(row_labels: rows, updated_at: @now) unless rows == zone.row_labels
      end
      TicketSet.where(seat_chart_id: @chart.id).find_each do |set|
        map = set.zone_map.deep_dup
        map["owners"].to_h.each_value do |sections|
          rows = sections[section.id.to_s]
          sections[section.id.to_s] = rows.map { |row| renames.fetch(row, row) }.uniq if rows.is_a?(Array)
        end
        set.update_columns(zone_map: map, updated_at: @now) unless map == set.zone_map
      end
    end

    # ---- Tables ----

    def tables!(section, parts)
      raise Invalid, "The chart did not arrive whole. Reload the page and try again." unless parts.all?(Hash) && parts.map { |part| key(part) }.uniq.size == parts.size

      have = section.tables.to_a.index_by(&:key)
      gone = have.except(*parts.map { |part| key(part) }).values
      SeatTable.where(id: gone.map(&:id)).delete_all if gone.any?
      labels = parts.map { |part| part["label"].to_s.strip }
      raise Invalid, "A table in #{section.name} needs a name of letters and numbers, up to 12." unless labels.all? { |label| label.match?(ROW) }
      raise Invalid, "#{section.name} has two tables named #{labels.tally.find { |_, count| count > 1 }.first}." unless labels.uniq.size == labels.size

      # Out of the way first, so two tables can trade names.
      moving = parts.filter_map { |part| (table = have[key(part)]) && table.label != part["label"].to_s.strip && table.id }
      SeatTable.where(id: moving).update_all("label = '~' || id") if moving.any?
      parts.each do |part|
        table = have[key(part)] || section.tables.build(key: key(part))
        shape = part["shape"].to_s.in?(SeatTable::SHAPES) ? part["shape"].to_s : "round"
        table.assign_attributes(label: part["label"].to_s.strip, x: number(part["x"], PLACE), y: number(part["y"], PLACE),
                                width: number(part["width"], SIZE), height: number(part["height"], SIZE), shape: shape, rotation: turn(part["rotation"]),
                                sides: (SeatSection::TABLE_SIDES & Array(part["sides"]).map(&:to_s)).join(" ").presence,
                                hand: ActiveModel::Type::Boolean.new.cast(part["hand"]) || false)
        table.save!(validate: false) if table.changed?
      end
      section.tables.reset
    end
  end
end
