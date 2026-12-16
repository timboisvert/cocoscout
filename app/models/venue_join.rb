# frozen_string_literal: true

# Two venues, or two rooms of one venue, that were joined into one, and
# everything the join moved. Undo reads it and puts each thing back where it
# was, unless it has been moved again since.
#
# moved: { "rows" => [ [table, column, from, to, [ids]] ],
#          "json" => [ [table, column, row id, [path], from] ],
#          "fields" => [ [table, id, { column => what it was }] ],
#          "names" => [other names the kept venue took on] }
class VenueJoin < ApplicationRecord
  belongs_to :joined_by, class_name: "User", optional: true
  belongs_to :undone_by, class_name: "User", optional: true

  validates :kind, inclusion: { in: VenueLookalike::KINDS.keys }

  scope :standing, -> { where(undone_at: nil) }

  def room? = kind == "room"
  def kept = @kept ||= VenueLookalike.record_class(kind).find_by(id: kept_id)
  def gone = @gone ||= VenueLookalike.record_class(kind).find_by(id: gone_id)

  def rows_moved(table) = Array(moved["rows"]).select { |row| row.first == table }.sum { |row| row.last.size }

  # What was kept here may itself have been joined into another since: that
  # join is undone first.
  def undo!(by: nil)
    raise VenueMerge::Refused, "Undo the later join first: #{kept.name} is now part of #{kept.joined_into.name}." if kept&.joined_into

    transaction do
      lock!
      next if undone_at

      PlaceMoves.new(moved).put_back!
      kept&.update_columns(also_called: kept.also_called - Array(moved["names"])) unless room?
      update!(undone_at: Time.current, undone_by: by)
      VenueLookalike.about(kind, gone_id).where(answer: "same").update_all(answer: "different", answered_by_id: by&.id, answered_at: Time.current)
    end
    true
  end
end
