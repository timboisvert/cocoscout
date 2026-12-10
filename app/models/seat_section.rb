# frozen_string_literal: true

# One part of a chart: rows of seats, tables with seats around them, or a
# standing area sold by count. A ticket type's zone is one or more sections.
# best_order says how Best available walks a seated section: from the center
# of each row out ("center") or from the front ("front").
#
# A section sits where it is dragged (x, y are its top left corner); its
# seats are placed from there by layout!. Tables have a shape (round,
# square, long) and so many in each row across the room.
class SeatSection < ApplicationRecord
  class Locked < StandardError; end

  KINDS = %w[rows tables standing].freeze
  KIND_LABELS = { "rows" => "Rows of seats", "tables" => "Tables", "standing" => "Standing area" }.freeze
  BEST_ORDERS = %w[center front].freeze
  TABLE_SHAPES = %w[round square long].freeze
  TABLE_SHAPE_LABELS = { "round" => "Round", "square" => "Square", "long" => "Long" }.freeze
  # How a group of tables sells (Ticketing::Tables): seat by seat, to one
  # party priced per seat, or the whole table for one price.
  TABLE_SALES = %w[party table seats].freeze
  TABLE_SALE_LABELS = { "party" => "To one party, priced per seat", "table" => "The whole table for one price", "seats" => "Seat by seat. Parties may share a table." }.freeze
  # The strip across a section's top that carries its name, the gutter down
  # its left for row letters, and the space between tables.
  HEAD = 30
  GUTTER = 26
  GAP = 26
  SEAT = 22
  STANDING_SIZE = [ 260, 90 ].freeze

  belongs_to :seat_chart, inverse_of: :sections
  has_many :seats, -> { order(:row_label, :number) }, dependent: :destroy, inverse_of: :seat_section
  has_many :ticket_tier_zones, dependent: :destroy
  has_many :tickets, dependent: :restrict_with_error

  validates :name, presence: true, length: { maximum: 60 }
  validates :kind, inclusion: { in: KINDS }
  validates :best_order, inclusion: { in: BEST_ORDERS }
  validates :table_shape, inclusion: { in: TABLE_SHAPES }
  validates :table_sale, inclusion: { in: TABLE_SALES }
  validates :party_minimum, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 60 }, allow_nil: true
  validates :tables_per_row, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 12 }
  validates :standing_capacity, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :standing, -> { where(kind: "standing") }
  scope :seated, -> { where.not(kind: "standing") }

  def standing? = kind == "standing"
  def seated? = !standing?
  def tables? = kind == "tables"
  # Its tables each go to one party (per seat, or for one price).
  def party_tables? = tables? && table_sale != "seats"
  def table_sale_label = TABLE_SALE_LABELS.fetch(table_sale)
  def kind_label = KIND_LABELS.fetch(kind)
  def live_seats = seats.where(killed: false)
  def live_seat_count = standing? ? standing_capacity : live_seats.count

  # Rows in order, each with its seats in number order.
  def rows
    seats.group_by(&:row_label).sort_by { |label, _| [ label.length, label ] }.map { |label, row| [ label, row.sort_by(&:number) ] }
  end

  # The numbers the chart's panel shows and changes: how many rows (or
  # tables), how many seats in each, and where the numbering starts.
  def row_count = rows.size
  def per_row = rows.map { |_, row| row.size }.max.to_i
  def first_row = rows.first&.first
  def first_number = seats.map(&:number).min

  # A ticket was ever issued for a seat here: its seats keep their numbers.
  def on_tickets? = Ticket.where(seat_section_id: id).exists?

  # Add rows of seats: `count` rows from `first_row` ("A"), `per_row` seats
  # each, numbered from `first_number`. Tables: each row is a table of
  # `per_row` seats. Seats already there keep their ids (a seat on a ticket
  # must). Returns the seats made.
  def add_rows!(count:, per_row:, first_row: "A", first_number: 1)
    count = count.to_i.clamp(1, 60)
    per_row = per_row.to_i.clamp(1, 60)
    label = first_row.to_s.strip.upcase.presence || "A"
    made = []
    transaction do
      count.times do |r|
        row = next_row_label(label, r)
        per_row.times do |n|
          number = first_number.to_i + n
          made << seats.find_or_create_by!(row_label: row, number: number) { |s| s.label = "#{row} #{number}" }
        end
      end
      layout!
    end
    made
  end

  # Exactly `count` rows (or tables) of `per_row` seats, from where the
  # numbering starts today. Seats past the new edges go; one that was ever
  # on a ticket stays and is marked not for sale instead.
  def resize!(count:, per_row:)
    count = count.to_i.clamp(1, 60)
    per_row = per_row.to_i.clamp(1, 60)
    first = first_row || (tables? ? "T1" : "A")
    from = first_number || 1
    kept_rows = (0...count).map { |r| next_row_label(first, r) }
    numbers = from..(from + per_row - 1)
    transaction do
      kept_rows.each { |row| numbers.each { |number| seats.find_or_create_by!(row_label: row, number: number) { |s| s.label = "#{row} #{number}" } } }
      extra = seats.reload.reject { |seat| kept_rows.include?(seat.row_label) && numbers.cover?(seat.number) }
      ticketed = Ticket.where(seat_id: extra.map(&:id)).distinct.pluck(:seat_id)
      Seat.where(id: ticketed).update_all(killed: true, updated_at: Time.current)
      Seat.where(id: extra.map(&:id) - ticketed).destroy_all
      layout!
    end
  end

  # Number the rows from `first_row` and the seats from `first_number`,
  # keeping every seat where it is. Refused once a ticket names a seat here.
  def renumber!(first_row: nil, first_number: nil)
    first = first_row.to_s.gsub(/[^A-Za-z0-9]/, "").upcase.first(4).presence || self.first_row
    from = first_number.presence&.to_i&.clamp(1, 9_999) || self.first_number
    return if first == self.first_row && from == self.first_number
    raise Locked, "#{name} has tickets on its seats, so their numbers stay as they are." if on_tickets?

    groups = rows
    transaction do
      Seat.where(seat_section_id: id).update_all("row_label = '~' || row_label")
      groups.each_with_index do |(_, row), r|
        label = next_row_label(first, r)
        row.each_with_index { |seat, i| seat.update_columns(row_label: label, number: from + i, label: "#{label} #{from + i}", updated_at: Time.current) }
      end
      seats.reset
    end
  end

  # "A".."Z", then "AA", "AB"...; tables "T1", "T2"...
  def next_row_label(first, offset)
    return "#{first.sub(/\d+\z/, '')}#{first[/\d+\z/].to_i + offset}" if first.match?(/\d\z/)

    label = first.dup
    offset.times { label = label.succ }
    label
  end

  # Place every seat from where the section sits: rows top to bottom with
  # the seats centered, a table's seats around its top. Sets the section's
  # size and each seat's best_rank (its section's place in the chart, then
  # the row from the front, then the distance from the row's middle). A
  # section that has never been placed lands centered under everything else.
  def layout!
    seats.reset
    fresh = width.to_i.zero? && height.to_i.zero?
    size, places = geometry
    self.width, self.height = size
    if fresh
      self.x = [ (SeatChart::WIDTH - width) / 2, 20 ].max
      self.y = seat_chart.next_y
    end
    base = position.to_i * 100_000
    now = Time.current
    places.each { |seat, dx, dy, rank| seat.update_columns(x: x + dx, y: y + dy, best_rank: base + rank, updated_at: now) }
    save!(validate: false)
  end

  # Slide the section, and its seats with it, to a new top left corner.
  def move_to!(new_x, new_y)
    new_x = new_x.to_i.clamp(0, 3_000)
    new_y = new_y.to_i.clamp(0, 6_000)
    dx = new_x - x
    dy = new_y - y
    return if dx.zero? && dy.zero?

    transaction do
      seats.update_all([ "x = x + ?, y = y + ?, updated_at = ?", dx, dy, Time.current ])
      update_columns(x: new_x, y: new_y, updated_at: Time.current)
    end
  end

  # Each table's top, for the picture: where its middle is, and its size.
  def table_tops
    return [] unless tables?

    table_geometry.last.map { |top| top.merge(cx: x + top[:cx], cy: y + top[:cy]) }
  end

  private

  # [[width, height], [[seat, dx, dy, rank], ...]] from the section's corner.
  def geometry
    return [ (width.to_i.zero? ? STANDING_SIZE : [ width, height ]), [] ] if standing?
    return table_geometry.first(2) if tables?

    pitch = SeatChart::PITCH
    groups = rows
    widest = groups.map { |_, row| row.size }.max.to_i
    inner = [ widest * pitch, 120 ].max
    center = GUTTER + inner / 2
    places = []
    groups.each_with_index do |(_, row), r|
      offset = center - (row.size - 1) * pitch / 2
      row.each_with_index do |seat, i|
        from_middle = (i - (row.size - 1) / 2.0).abs
        rank = best_order == "front" ? r * 1000 + i : r * 1000 + (from_middle * 2).round
        places << [ seat, offset + i * pitch, HEAD + r * pitch, rank ]
      end
    end
    [ [ GUTTER + inner + 10, HEAD + [ groups.size - 1, 0 ].max * pitch + 18 ], places ]
  end

  # Tables in rows across the section, `tables_per_row` to a row; every
  # table gets the room the biggest one needs. Returns the size, the seats'
  # places, and the tops.
  def table_geometry
    groups = rows
    most = groups.map { |_, row| row.size }.max.to_i.clamp(1, 60)
    top_w, top_h, reach_x, reach_y = table_top(most)
    cell_w = 2 * reach_x + SEAT + GAP
    cell_h = 2 * reach_y + SEAT + GAP
    across = [ tables_per_row, [ groups.size, 1 ].max ].min
    places = []
    tops = []
    groups.each_with_index do |(label, row), t|
      cx = (t % tables_per_row) * cell_w + cell_w / 2
      cy = HEAD + (t / tables_per_row) * cell_h + cell_h / 2 - GAP / 2
      tops << { label: label, cx: cx, cy: cy, width: top_w, height: top_h, shape: table_shape }
      seat_offsets(row.size, top_w, top_h).each_with_index { |(dx, dy), i| places << [ row[i], cx + dx, cy + dy, t * 100 + i ] }
    end
    lines = (groups.size + tables_per_row - 1) / tables_per_row
    [ [ across * cell_w, HEAD + [ lines, 1 ].max * cell_h - GAP / 2 ], places, tops ]
  end

  # A table top big enough for `count` seats: [width, height, how far a
  # seat's middle sits from the table's middle, across and down].
  def table_top(count)
    case table_shape
    when "square"
      side = [ (count / 4.0).ceil * 26, 44 ].max
      [ side, side, side / 2 + 15, side / 2 + 15 ]
    when "long"
      length = [ (count / 2.0).ceil * 26, 52 ].max
      [ length, 34, length / 2, 17 + 15 ]
    else
      ring = [ (count * 26 / (2 * Math::PI)).ceil + 4, 34 ].max
      [ 2 * (ring - 15), 2 * (ring - 15), ring, ring ]
    end
  end

  # Where each of a table's seats sits, from the table's middle.
  def seat_offsets(count, top_w, top_h)
    case table_shape
    when "square"
      per_side = (count / 4.0).ceil
      sides = [ [ 0, -1 ], [ 1, 0 ], [ 0, 1 ], [ -1, 0 ] ]
      (0...count).map do |i|
        ax, ay = sides[i / per_side]
        on_side = [ count - (i / per_side) * per_side, per_side ].min
        along = top_w * ((i % per_side) + 0.5) / on_side - top_w / 2.0
        ax.zero? ? [ along.round, ay * (top_h / 2 + 15) ] : [ ax * (top_w / 2 + 15), along.round ]
      end
    when "long"
      above = (count / 2.0).ceil
      (0...count).map do |i|
        top = i < above
        on_side = top ? above : count - above
        along = top_w * ((top ? i : i - above) + 0.5) / on_side - top_w / 2.0
        [ along.round, (top ? -1 : 1) * (top_h / 2 + 15) ]
      end
    else
      ring = top_w / 2 + 15
      (0...count).map do |i|
        angle = 2 * Math::PI * i / count - Math::PI / 2
        [ (ring * Math.cos(angle)).round, (ring * Math.sin(angle)).round ]
      end
    end
  end
end
