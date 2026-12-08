# frozen_string_literal: true

# The words of the two notices about a sales tax return coming due.
# Rendering a missing key raises, so they're seeded here.
class SeedSalesTaxTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[sales_tax_return_due_soon sales_tax_return_due_today].freeze

  def up
    SalesTaxTemplates.ensure!(keys: KEYS)
  end

  def down
    ContentTemplate.where(key: KEYS).delete_all
  end
end
