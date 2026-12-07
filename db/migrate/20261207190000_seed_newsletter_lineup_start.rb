# frozen_string_literal: true

# The words a new email begins with when it is started from several dates
# ticked on the new email page (FollowerEmailStarts.from_shows). Rendering a
# missing key raises, so it is seeded here.
class SeedNewsletterLineupStart < ActiveRecord::Migration[8.1]
  KEYS = %w[follower_start_lineup].freeze

  def up
    FollowerTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
