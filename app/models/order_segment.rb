# frozen_string_literal: true

# A stretch of a running order (Tim, 2026-12-18). On a date it has its own
# hours, and its own answer to whether each act in it has a time: with no
# times of their own, everyone cast in the segment is needed for the
# segment's hours. A production's order has segments too, with names only;
# a date copies them with the order, and hours and times are the date's.
# An order has none until a second is wanted; then the first holds what was
# there. A show role (the host, a stage manager) covers the whole show
# unless it is put in a segment (Tim, 2026-12-18).
class OrderSegment < ApplicationRecord
  belongs_to :show, optional: true
  belongs_to :production, optional: true
  has_many :roles, dependent: :nullify

  validates :name, length: { maximum: 60 }
  validate :one_owner

  default_scope { order(:position, :id) }

  def owner = show || production

  # "Early", or "Segment 2" for one nobody named.
  def label(number = nil)
    name.presence || "Segment #{number || (owner.order_segments.to_a.index(self).to_i + 1)}"
  end

  # "8:00 to 10:00 PM", "8:00 PM", or nil with no hours.
  def hours
    return nil unless starts_minute

    [ SpotTimes.clock(starts_minute), SpotTimes.clock(ends_minute) ].compact.join(" to ").sub(/ (AM|PM) to (.+ \1)\z/, ' to \2')
  end

  # Keeps an order in its segments' places: show roles, then the acts
  # segment by segment, as they were put. An act in no segment joins the last.
  def self.arrange!(roles, segments)
    return if segments.empty?

    known = segments.map(&:id)
    standing, lineup = roles.to_a.partition { |role| role.standing? && !known.include?(role.order_segment_id) }
    lineup.reject { |role| known.include?(role.order_segment_id) }.each { |role| role.update_columns(order_segment_id: segments.last.id) }
    ordered = segments.flat_map { |segment| lineup.select { |role| role.order_segment_id == segment.id } }
    (standing + ordered).each_with_index { |role, index| role.update_columns(position: index) unless role.position == index }
  end

  private

  def one_owner
    errors.add(:base, "A segment is a date’s or a production’s.") unless show_id.present? ^ production_id.present?
  end
end
