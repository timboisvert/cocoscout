# frozen_string_literal: true

# The words the newsletter tool needs (newsletters plan, steps 4 to 8):
# what a new email begins with at each starting point
# (FollowerEmailStarts), and the notifications about a scheduled email.
# Rendering a missing key raises, so they are seeded here.
class SeedNewsletterToolTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[follower_start_announce follower_start_this_month follower_start_just_added follower_start_last_chance
            follower_start_thank_you follower_start_plain
            newsletter_let_through_scheduled newsletter_scheduled_sent newsletter_scheduled_missed].freeze

  def up
    FollowerTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
