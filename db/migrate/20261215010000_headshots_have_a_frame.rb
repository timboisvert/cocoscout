# frozen_string_literal: true

# Which part of a headshot is shown (HeadshotFrame). Headshots from before
# this have none, and are cut from the middle as they were.
class HeadshotsHaveAFrame < ActiveRecord::Migration[8.1]
  def change
    add_column :profile_headshots, :frame, :jsonb
  end
end
