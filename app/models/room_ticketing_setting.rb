# frozen_string_literal: true

# Ticketing's side of a room (advanced ticketing plan §0): how tickets in it
# are sold (general admission by count, reserved seats, or mixed: standing
# areas by count and seated sections by seat), the chart that draws it, and
# directions for buyers.
#
# A room has one default chart (Tim, 2026-12-10), whichever way it sells:
# the chart it sells seats on when it sells by the seat, and the one a
# production means by "the room's default chart". The first chart drawn for
# a room is its default (SeatChart#become_the_rooms_default); the room's
# choice is general admission or seats on that chart, never seats with no
# chart. The room itself (LocationSpace) knows nothing of
# this: rooms are on every plan, ticketing is Pro, and the dependency runs one
# way. Made lazily, like TicketingProfile.for.
class RoomTicketingSetting < ApplicationRecord
  SEATING_MODES = %w[general reserved mixed].freeze
  SEATING_MODE_LABELS = { "general" => "General admission", "reserved" => "Reserved seats", "mixed" => "Mixed: seats and standing" }.freeze

  belongs_to :organization
  belongs_to :location_space
  belongs_to :default_seat_chart, class_name: "SeatChart", optional: true

  validates :seating_mode, inclusion: { in: SEATING_MODES }
  validates :buyer_directions, length: { maximum: 500 }
  validate :chart_is_this_rooms

  def self.for(room)
    find_by(location_space: room) || create!(organization: room.location.organization, location_space: room)
  rescue ActiveRecord::RecordNotUnique
    find_by!(location_space: room)
  end

  def seating_mode_label = SEATING_MODE_LABELS.fetch(seating_mode)
  def seated? = seating_mode != "general"

  # Seat charts arrive with step 4a of the plan; until then there are none.
  def self.seating_built?
    Object.const_defined?(:SeatChart)
  end

  # The room's charts, when seating has been built (step 4a).
  def charts
    return [] unless self.class.seating_built?

    SeatChart.where(location_space_id: location_space_id).order(:name)
  end

  # The room's charts that can be chosen, the first drawn first.
  def usable_charts
    self.class.seating_built? ? SeatChart.usable.where(location_space_id: location_space_id).order(:id) : []
  end

  # "General admission" or "Seats on Cabaret layout".
  def sells_words = seated? && default_seat_chart ? "Seats on #{default_seat_chart.name}" : "General admission"

  # `chart` is the room's default chart from now on. A room that sells by
  # the seat sells on it; with no chart left, the room sells by count.
  def default_to!(chart)
    update!(default_seat_chart: chart, seating_mode: chart && seated? ? chart.kind : "general")
  end

  # The default chart is going away (archived or deleted): the oldest of
  # the room's other charts takes its place, or none does.
  def pass_default_on!(from)
    default_to!(usable_charts.where.not(id: from.id).first) if default_seat_chart_id == from.id
  end

  # Dates in this room with seats sold on the room's default chart: neither
  # the date nor its production chose a chart, so the room's can't change
  # under them. by_the_room: only those that sell by the seat because the
  # room does (the ones a change to general admission would reach).
  def dates_with_seats_sold(by_the_room: false)
    return [] unless default_seat_chart_id

    sold = Ticket.where(status: Ticket::SOLD_STATUSES).where.not(seat_id: nil).select(:ticket_listing_id)
    TicketListing.joins(:show).where(shows: { location_space_id: location_space_id }, id: sold, seat_chart_id: nil).select do |listing|
      setup = listing.production_ticketing
      setup&.seat_chart_id.nil? && (!by_the_room || (listing.seating_mode.blank? && setup&.seating_mode.blank?))
    end
  end

  # Why the room's choice can't change under those dates, in the words a
  # production's Seating tab uses.
  def self.seats_sold_words(dates, chart)
    one = dates.size == 1
    "#{dates.size} #{'date'.pluralize(dates.size)} #{one ? 'has' : 'have'} seats sold on #{chart.name}. Give #{one ? 'it its' : 'them their'} own seating choice first, or refund and move those tickets."
  end

  private

  def chart_is_this_rooms
    return if default_seat_chart_id.nil? || !self.class.seating_built? || default_seat_chart.nil?

    errors.add(:default_seat_chart, "is drawn for another room") unless default_seat_chart.location_space_id == location_space_id
  end
end
