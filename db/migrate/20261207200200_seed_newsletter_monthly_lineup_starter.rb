# frozen_string_literal: true

# The words of the "Monthly lineup" starter (NewsletterStarters), one of
# the templates every organization starts with: its subject and its heading.
class SeedNewsletterMonthlyLineupStarter < ActiveRecord::Migration[8.1]
  KEYS = %w[follower_start_monthly_lineup].freeze

  def up
    FollowerTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
