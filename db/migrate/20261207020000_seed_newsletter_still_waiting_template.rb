# frozen_string_literal: true

# The words of the superadmins' morning reminder that a newsletter is still
# waiting for a look (Tim, 2026-12-07). Rendering a missing key raises, so it
# is seeded here.
class SeedNewsletterStillWaitingTemplate < ActiveRecord::Migration[8.1]
  KEYS = %w[superadmin_newsletter_still_waiting].freeze

  def up
    SuperadminTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
