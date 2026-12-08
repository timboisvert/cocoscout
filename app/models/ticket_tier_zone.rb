# frozen_string_literal: true

# A ticket type's zone on a chart, one section at a time: "Balcony sells as
# General", or some of a section's rows (or tables), "Orchestra rows A to C
# sell as Premium". No rows named means the whole section, and whatever rows
# it gains later. A ticket type with no zone on a seated date sells nothing
# there.
class TicketTierZone < ApplicationRecord
  belongs_to :ticket_tier
  belongs_to :seat_section

  validates :seat_section_id, uniqueness: { scope: :ticket_tier_id }

  def whole? = row_labels.empty?
  def covers?(seat) = seat.seat_section_id == seat_section_id && (whole? || row_labels.include?(seat.row_label))
end
