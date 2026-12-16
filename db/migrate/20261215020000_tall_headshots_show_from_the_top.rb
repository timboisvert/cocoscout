# frozen_string_literal: true

# The tall headshots from before frames (20261215010000) are shown from their
# top, as a new one is (HeadshotFrame.place). Cut from the middle, about one
# in five lost the top of the head. Tim, 2026-12-15: "Yes, all of them."
#
# Storage has measured most pictures already, so those are done here. The few
# it has not are placed by the job, which also makes the small pictures, so
# the first page a headshot is on does not wait for them. The jobs wait an
# hour: the servers still running the version before this do not know them.
class TallHeadshotsShowFromTheTop < ActiveRecord::Migration[8.1]
  # A headshot 4 wide by 5 tall is the shape shown; this near to it is left whole.
  TALL = 0.8 * 0.98

  def up
    rows = select_rows(<<~SQL.squish)
      SELECT profile_headshots.id, active_storage_blobs.metadata
      FROM profile_headshots
      JOIN active_storage_attachments ON active_storage_attachments.record_type = 'ProfileHeadshot'
        AND active_storage_attachments.record_id = profile_headshots.id AND active_storage_attachments.name = 'image'
      JOIN active_storage_blobs ON active_storage_blobs.id = active_storage_attachments.blob_id
      WHERE profile_headshots.frame IS NULL
      ORDER BY profile_headshots.id
    SQL

    later = rows.filter_map do |id, metadata|
      width, height = sides(metadata)
      next [ id, true ] unless width
      next unless width / height.to_f < TALL

      frame = { left: 0, top: 0, width: width, of_width: width, of_height: height, by_hand: false }
      execute("UPDATE profile_headshots SET frame = #{connection.quote(frame.to_json)}::jsonb WHERE id = #{Integer(id)}")
      [ id, false ]
    end
    ask_for_pictures(later)
  end

  # The frames a performer placed stay. Only the ones put here, and any put by
  # CocoScout since, go.
  def down
    execute("UPDATE profile_headshots SET frame = NULL WHERE frame ->> 'by_hand' = 'false'")
  end

  private

  def sides(metadata)
    measured = JSON.parse(metadata.presence || "{}").values_at("width", "height").map(&:to_i)
    measured if measured.all?(&:positive?)
  rescue JSON::ParserError
    nil
  end

  # A few seconds apart, so nothing else in the queue waits behind them.
  # Not in development, where every branch's server shares one queue.
  def ask_for_pictures(headshots)
    return if Rails.env.development?

    ProfileHeadshot.reset_column_information
    headshots.each_with_index do |(id, place), turn|
      ProfileHeadshotPicturesJob.set(wait: 1.hour + (turn * 3).seconds).perform_later(ProfileHeadshot.find(id), place: place)
    end
  end
end
