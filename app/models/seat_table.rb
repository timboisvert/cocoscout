# frozen_string_literal: true

# One table in a group of tables on a seat chart: where its middle is, its
# shape and size, how far it is turned, and the sides that have seats. Its
# seats are the section's seats whose row_label is its label. A table moved
# or turned by hand (hand) stays where it was put when its group is laid
# out again.
class SeatTable < ApplicationRecord
  SHAPES = %w[round square long half booth].freeze
  SHAPE_LABELS = { "round" => "Round", "square" => "Square", "long" => "Long", "half" => "Half round", "booth" => "Booth" }.freeze

  belongs_to :seat_section, inverse_of: :tables

  validates :label, presence: true, length: { maximum: 12 }, uniqueness: { scope: :seat_section_id }
  validates :shape, inclusion: { in: SHAPES }

  # What a map needs to draw its top.
  def top
    { key: key, label: label, cx: x, cy: y, width: width, height: height, shape: shape, rotation: rotation, sides: sides.to_s.split }
  end
end
