# frozen_string_literal: true

# A label on a seat chart (Tim, 2026-12-08): the stage, the bar, an
# entrance. It sells nothing; it helps a buyer find the way. Placed by
# dragging, like a section.
class SeatChartLabel < ApplicationRecord
  KINDS = %w[stage bar entrance].freeze
  KIND_LABELS = { "stage" => "Stage", "bar" => "Bar", "entrance" => "Entrance" }.freeze
  # How big each kind is drawn, in chart units.
  SIZES = { "stage" => [ 400, 24 ], "bar" => [ 220, 18 ], "entrance" => [ 140, 18 ] }.freeze

  belongs_to :seat_chart, inverse_of: :labels

  validates :kind, inclusion: { in: KINDS }
  validates :text, presence: true, length: { maximum: 30 }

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
    self.width, self.height = SIZES.fetch(kind, SIZES["bar"]) if width.to_i.zero?
  end
end
