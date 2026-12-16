# frozen_string_literal: true

# The words of the two notices CocoScout gets about shared venues. Rendering
# a missing key raises, so they're seeded here.
class SeedVenueNotices < ActiveRecord::Migration[8.1]
  KEYS = %w[superadmin_venues_look_alike superadmin_venue_correction].freeze

  def up = SuperadminTemplates.ensure!(keys: KEYS)

  def down = ContentTemplate.where(key: KEYS).delete_all
end
