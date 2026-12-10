# frozen_string_literal: true

# Today's seat layouts, written down (seat charts plan, "The port is pinned
# before it is made"). Every case is one section laid out by
# SeatSection's own maths, from its top left corner: its size, where each
# seat sits, each seat's rank, and each table's top. The file at PATH is
# what the JavaScript geometry must reproduce to the unit
# (spec/javascript/geometry.test.mjs), so no chart shifts the first time
# the designer lays it out again.
#
# Write the file again (only when the Ruby layout is meant to change):
#   REGENERATE_SEAT_GOLDEN=1 bundle exec rspec spec/models/seat_layout_golden_spec.rb
module SeatLayoutGolden
  PATH = Rails.root.join("spec/fixtures/files/seat_layouts.json")

  ROW_COUNTS = [
    [ 1 ], [ 2 ], [ 3 ], [ 5 ], [ 10 ], [ 13 ], [ 40 ],
    [ 4, 4 ], [ 10, 10, 10 ], [ 13, 13, 13, 13 ], [ 7 ] * 12,
    [ 3, 5, 4 ], [ 10, 8, 6, 4 ], [ 1, 7 ], [ 15, 18, 21 ], [ 2, 3, 2, 3, 2 ]
  ].freeze
  SIDES = (1..4).flat_map { |n| SeatSection::TABLE_SIDES.combination(n).to_a }.freeze
  # [seats at each table, tables in each row across]
  TABLE_GROUPS = [ [ [ 4 ] * 5, 3 ], [ [ 2 ] * 7, 4 ], [ [ 6, 6 ], 4 ], [ [ 3, 8, 5, 2 ], 2 ], [ [ 10 ] * 9, 12 ] ].freeze

  module_function

  def compute
    { "rows" => row_cases, "tables" => table_cases }
  end

  def row_cases
    SeatSection::BEST_ORDERS.flat_map do |best_order|
      ROW_COUNTS.map do |counts|
        section = build(kind: "rows", best_order: best_order, counts: counts, first: "A")
        size, places = section.send(:geometry)
        { "best_order" => best_order, "counts" => counts, "size" => size, "places" => places_of(section, places), "ranks" => ranks_of(section) }
      end
    end
  end

  # One table of every shape, with every choice of sides, for 1 to 12
  # seats; then a few groups of tables across a section.
  def table_cases
    singles = SeatSection::TABLE_SHAPES.product([ nil ] + SIDES, (1..12).to_a).map { |shape, sides, seats| table_case(shape, sides, [ seats ], 1) }
    groups = SeatSection::TABLE_SHAPES.product([ nil, %w[bottom], %w[left right], %w[top right bottom] ], TABLE_GROUPS).map { |shape, sides, (counts, per_row)| table_case(shape, sides, counts, per_row) }
    singles + groups
  end

  def table_case(shape, sides, counts, per_row)
    section = build(kind: "tables", counts: counts, first: "T1", table_shape: shape, tables_per_row: per_row, table_sides: sides&.join(" "))
    size, places, tops = section.send(:table_geometry)
    { "shape" => shape, "sides" => sides, "counts" => counts, "per_row" => per_row, "size" => size,
      "tops" => tops.map { |top| top.slice(:label, :cx, :cy, :width, :height).stringify_keys },
      "places" => places_of(section, places), "ranks" => ranks_of(section) }
  end

  def build(kind:, counts:, first:, **attrs)
    section = SeatSection.new(name: "Golden", kind: kind, position: 0, **attrs)
    counts.each_with_index do |count, r|
      label = section.next_row_label(first, r)
      count.times { |n| section.seats.build(row_label: label, number: n + 1, label: "#{label} #{n + 1}") }
    end
    section
  end

  # [[row or table index, seat index, dx, dy, rank], ...]
  def places_of(section, places)
    index = seat_index(section)
    places.map { |seat, dx, dy, rank| [ *index.fetch(seat), dx, dy, rank ] }
  end

  def ranks_of(section)
    index = seat_index(section)
    section.ranks.map { |seat, rank| [ *index.fetch(seat), rank ] }
  end

  def seat_index(section)
    section.rows.each_with_index.flat_map { |(_, row), r| row.each_with_index.map { |seat, i| [ seat, [ r, i ] ] } }.to_h.compare_by_identity
  end
end
