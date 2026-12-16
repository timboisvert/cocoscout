# frozen_string_literal: true

# Which part of a headshot is shown (HeadshotFrame). The tall ones from before
# this get theirs in the next migration; the rest have none.
class HeadshotsHaveAFrame < ActiveRecord::Migration[8.1]
  def change
    add_column :profile_headshots, :frame, :jsonb
  end
end
