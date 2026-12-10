# frozen_string_literal: true

# A room drawn for selling seats (advanced ticketing plan §1): sections of
# rows, tables and standing areas, each seat with a place on the page. Drawn
# for one room and owned by Ticketing (the room never points back). A
# production or a date picks a chart; a ticket type's zone is a set of its
# sections. Its kind is what it holds: all seats is reserved, any standing
# area makes it mixed.
#
# A section sits where it is dragged (Tim, 2026-12-08: "a room you arrange,
# not a form you fill in"); a new one lands under everything already there.
# Labels (stage, bar, entrance) sell nothing. The sections' order is the
# order Best available offers them in, top first.
class SeatChart < ApplicationRecord
  STATUSES = %w[draft active archived].freeze
  # The page the seats sit on, in chart units (SVG viewBox).
  WIDTH = 1000
  PITCH = 30
  MARGIN = 40

  belongs_to :organization
  belongs_to :location_space
  has_many :sections, -> { order(:position, :id) }, class_name: "SeatSection", dependent: :destroy, inverse_of: :seat_chart
  has_many :seats, through: :sections
  has_many :labels, -> { order(:id) }, class_name: "SeatChartLabel", dependent: :destroy, inverse_of: :seat_chart
  has_many :production_ticketings, dependent: :nullify
  has_many :ticket_listings, dependent: :nullify

  validates :name, presence: true, length: { maximum: 80 }
  validates :status, inclusion: { in: STATUSES }

  scope :usable, -> { where(status: %w[draft active]) }
  # What a chart picker offers: the charts that can sell, in rooms of
  # locations still in use (an archived location's leave every picker), plus
  # whichever chart the record being edited already has, so saving a
  # production or a date never blanks the chart it was on.
  scope :pickable, ->(*keep_ids) {
    usable.where(location_space_id: LocationSpace.joins(:location).merge(Location.active).select(:id)).or(where(id: keep_ids.flatten.compact))
  }

  def room = location_space

  # The room sells on this chart: every date there, unless a production or
  # a date chooses for itself (RoomTicketingSetting).
  def room_setting = RoomTicketingSetting.find_by(location_space_id: location_space_id)
  def sells_the_room? = room_setting.then { |setting| setting.present? && setting.seated? && setting.default_seat_chart_id == id }

  # Where this chart's prices are set: the productions selling tickets that
  # have a date still to come in its room, by name. Each one paints its
  # ticket types onto the chart on its Seating tab.
  def productions_playing
    coming = Show.where(location_space_id: location_space_id, canceled: false).where("date_and_time > ?", Time.current)
    organization.productions.active.joins(:production_ticketing).where(id: coming.select(:production_id)).order(:name)
  end
  def active? = status == "active"
  def archived? = status == "archived"

  # Seats that can be sold (killed ones aren't).
  def seat_count = seats.where(killed: false).count
  def standing_capacity = sections.standing.sum(:standing_capacity)
  def kind = sections.standing.exists? ? "mixed" : "reserved"
  def kind_label = kind == "mixed" ? "Seats and standing" : "Reserved seats"

  # Charts a listing or production is drawn from can't be removed, nor one
  # with a ticket on any of its seats.
  def in_use?
    production_ticketings.exists? || ticket_listings.exists? || Ticket.where(seat_section_id: sections.select(:id)).exists?
  end

  # A new chart starts with a stage across its top.
  after_create { labels.create!(kind: "stage", text: "Stage", x: (WIDTH - 400) / 2, y: 4) }

  # The lowest thing on the chart (a section's foot or a label's).
  def bottom
    [ sections.maximum(Arel.sql("y + height")).to_i, labels.maximum(Arel.sql("y + height")).to_i ].max
  end

  # The chart's size from what is on it, for the SVG viewBox. A room wider
  # than the page (a row of 40 seats) widens the picture.
  def height = [ bottom + MARGIN, 240 ].max

  def width
    [ WIDTH, sections.maximum(Arel.sql("x + width")).to_i + MARGIN / 2, labels.maximum(Arel.sql("x + width")).to_i + MARGIN / 2 ].max
  end

  # A new label: the stage across the top, anything else under the room.
  def add_label!(kind, text: nil)
    kind = kind.to_s.in?(SeatChartLabel::KINDS) ? kind.to_s : "stage"
    wide, tall = SeatChartLabel::SIZES.fetch(kind)
    taken = labels.where(kind: kind).exists?
    y = kind == "stage" && !taken ? 4 : bottom + 16
    labels.create!(kind: kind, text: text.to_s.squish.presence, x: (WIDTH - wide) / 2, y: y, width: wide, height: tall)
  end

  # "Tables", then "Tables 2": a name no other section here has.
  def free_section_name(base)
    names = sections.map(&:name)
    return base unless names.include?(base)

    (2..).each { |n| return "#{base} #{n}" unless names.include?("#{base} #{n}") }
  end

  # Where a new section lands: under everything already there.
  def next_y = [ bottom + MARGIN, MARGIN ].max

  # Place every section's seats again where the section sits, and rank them
  # (SeatSection#layout!). Called when the sections' order changes, since a
  # seat's rank leads with its section's place.
  def relayout!
    sections.reload.each(&:layout!)
  end

  # The sections in a new order (ids, top first): the order Best available
  # offers them in.
  def reorder!(ids)
    wanted = ids.map(&:to_i)
    ordered = sections.sort_by { |section| [ wanted.index(section.id) || wanted.size, section.position, section.id ] }
    transaction do
      ordered.each_with_index { |section, i| section.update_columns(position: i + 1, updated_at: Time.current) }
      relayout!
    end
  end

  # "72 seats at 18 tables · 12 seats in rows · standing room for 30".
  def summary
    live = Seat.where(seat_section_id: sections.map(&:id), killed: false).group(:seat_section_id).count
    tables = sections.select { |s| s.kind == "tables" }
    rows = sections.select { |s| s.kind == "rows" }
    parts = []
    if tables.any?
      count = tables.sum { |s| live[s.id].to_i }
      table_count = Seat.where(seat_section_id: tables.map(&:id)).distinct.count(:row_label)
      parts << "#{count} #{'seat'.pluralize(count)} at #{table_count} #{'table'.pluralize(table_count)}"
    end
    if rows.any?
      count = rows.sum { |s| live[s.id].to_i }
      parts << (tables.any? ? "#{count} #{'seat'.pluralize(count)} in rows" : "#{count} #{'seat'.pluralize(count)}")
    end
    parts << "standing room for #{standing_capacity}" if standing_capacity.positive?
    parts.presence&.join(" · ") || "Nothing in this room yet"
  end

  # The chart checked against the room's own numbers (its free page), one
  # quiet line each: [fine?, words]. A number the room doesn't have is not
  # mentioned. The room never reads the chart.
  def room_checks
    checks = []
    holds = seat_count + standing_capacity
    if room.capacity.to_i.positive?
      over = holds - room.capacity
      checks << [ over <= 0, "The room allows #{room.capacity} people and this chart holds #{holds}#{over.positive? ? ", #{over} more than the room allows" : ''}." ]
    end
    unless room.wheelchair_spaces.nil?
      spaces = seats.where(killed: false, kind: "wheelchair").count
      wanted = room.wheelchair_spaces
      words = "The room has #{wanted} wheelchair #{'space'.pluralize(wanted)}"
      checks << (spaces == wanted ? [ true, "#{words} and so does the chart." ] : [ false, "#{words} and the chart has #{spaces}." ])
    end
    checks
  end

  # One label for a seat: "Orchestra C 14" when the chart has more than one
  # seated section, else "C 14". A seat at a table that goes to one party is
  # its table ("Front tables, Table 9"): the party has the whole table.
  def seat_label(seat)
    several = sections.reject(&:standing?).size > 1
    if seat.seat_section.party_tables?
      table = seat.row_label.match?(/\AT\d+\z/) ? "Table #{seat.row_label[1..]}" : "Table #{seat.row_label}"
      return several ? "#{seat.seat_section.name}, #{table}" : table
    end
    several ? "#{seat.seat_section.name} #{seat.label}" : seat.label
  end
end
