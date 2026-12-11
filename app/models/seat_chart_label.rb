# frozen_string_literal: true

# A label on a seat chart (Tim, 2026-12-08): the stage, the bar, an
# entrance. It sells nothing; it helps a buyer find the way. Placed by
# dragging, like a section.
class SeatChartLabel < ApplicationRecord
  KINDS = %w[stage bar entrance sound_booth dance_floor pillar wall words].freeze
  KIND_LABELS = { "stage" => "Stage", "bar" => "Bar", "entrance" => "Entrance", "sound_booth" => "Sound booth", "dance_floor" => "Dance floor",
                  "pillar" => "Pillar", "wall" => "Wall", "words" => "Words" }.freeze
  # A pillar and a wall are drawn with no words on them.
  SILENT_KINDS = %w[pillar wall].freeze
  # A label is a box unless it has one of these: a box with a rounded front
  # (its lower edge, before it is turned), a half circle, or a circle.
  SHAPES = %w[rounded half circle].freeze
  SHAPE_LABELS = { "" => "A rectangle", "rounded" => "A rectangle with a rounded front", "half" => "A half circle", "circle" => "A circle" }.freeze
  # How big each kind starts, in chart units.
  SIZES = { "stage" => [ 400, 24 ], "bar" => [ 220, 18 ], "entrance" => [ 140, 18 ], "sound_booth" => [ 90, 60 ], "dance_floor" => [ 240, 180 ],
            "pillar" => [ 30, 30 ], "wall" => [ 300, 15 ], "words" => [ 150, 30 ] }.freeze

  belongs_to :seat_chart, inverse_of: :labels

  validates :kind, inclusion: { in: KINDS }
  validates :text, presence: true, length: { maximum: 30 }
  validates :shape, inclusion: { in: SHAPES }, allow_nil: true

  # [left, top, right, bottom] of the label, turned about its middle.
  def box
    return [ x, y, x + width, y + height ] if rotation.to_f.zero?

    cx = x + width / 2.0
    cy = y + height / 2.0
    cos = Math.cos(rotation * Math::PI / 180).abs
    sin = Math.sin(rotation * Math::PI / 180).abs
    half_w = (width * cos + height * sin) / 2
    half_h = (width * sin + height * cos) / 2
    [ cx - half_w, cy - half_h, cx + half_w, cy + half_h ]
  end

  before_validation do
    self.text = text.to_s.squish.presence || KIND_LABELS[kind]
    self.shape = shape.presence
    self.width, self.height = SIZES.fetch(kind, SIZES["bar"]) if width.to_i.zero?
  end
end
