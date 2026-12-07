# frozen_string_literal: true

# The words of the website form email and thank-you page. Rendering a missing
# key raises, so they're seeded here.
class SeedWebsiteFormTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[website_form_submission website_form_thanks_page].freeze

  def up
    WebsiteFormTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
