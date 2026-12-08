# frozen_string_literal: true

# The API's notice words (ApiTemplates). Rendering a missing key raises, so
# they're seeded here.
class SeedApiTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[api_webhook_disabled].freeze

  def up
    ApiTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
