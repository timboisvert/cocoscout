# frozen_string_literal: true

# The words a performer gets when someone writes to them from their public
# profile. Rendering a missing key raises, so they're seeded here.
class SeedProfileTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[profile_inquiry].freeze

  def up
    ProfileTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
