# frozen_string_literal: true

module Ticketing
  # A chart by itself, for the workspace's picture (no date, so no sales):
  # its labels, every section with the numbers its panel changes, each
  # table's top, and every seat with its kind and whether it's for sale.
  # The workspace redraws from this after every change it saves.
  class ChartPayload
    def self.for(chart)
      chart.sections.reset
      chart.labels.reset
      {
        id: chart.id, name: chart.name, status: chart.status,
        width: chart.width, height: chart.height,
        summary: chart.summary, checks: chart.room_checks,
        labels: labels(chart),
        sections: chart.sections.includes(:seats).map { |section| section_payload(section) }
      }
    end

    def self.labels(chart)
      chart.labels.map do |label|
        { id: label.id, kind: label.kind, text: label.text, x: label.x, y: label.y, width: label.width, height: label.height,
          rotation: label.rotation, shape: label.shape }
      end
    end

    # What every map needs to draw a section, sales or not.
    def self.section_shape(section)
      { id: section.id, name: section.name, kind: section.kind, x: section.x, y: section.y, width: section.width, height: section.height,
        rotation: section.rotation, free: section.free?,
        standing_capacity: section.standing_capacity, tables: section.table_tops,
        table_sale: (section.table_sale if section.tables?), party_minimum: section.party_minimum, reopen_empty_seats: section.reopen_empty_seats }
    end

    def self.section_payload(section)
      seats = section.seats.to_a
      section_shape(section).merge(
        kind_label: section.kind_label, position: section.position, best_order: section.best_order,
        table_shape: section.table_shape, tables_per_row: section.tables_per_row, table_sides: (section.tables? ? section.seat_sides : []),
        table_sale: section.table_sale, party_minimum: section.party_minimum, reopen_empty_seats: (section.reopen_empty_seats ? "1" : "0"),
        rows: section.row_count, per_row: section.per_row, first_row: section.first_row, first_number: section.first_number,
        count: section.standing? ? section.standing_capacity : seats.count { |s| !s.killed },
        locked: section.on_tickets?,
        seats: seats.map { |s| { id: s.id, label: s.label, row: s.row_label, x: s.x, y: s.y, kind: s.kind, status: (s.killed ? "killed" : "free"), note: s.note } }
      )
    end
  end
end
