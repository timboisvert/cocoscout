# frozen_string_literal: true

# The words of the three notices to managers about last year's 1099s.
# Rendering a missing key raises, so they're seeded here.
class SeedForm1099NoticeTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[forms_1099_to_create forms_1099_due_soon forms_1099_due_today].freeze

  def up
    Form1099Templates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
