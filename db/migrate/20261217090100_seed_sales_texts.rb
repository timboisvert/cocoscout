# frozen_string_literal: true

# The sales emails, the starting texts for replies, and the footer, as first
# written, with their four programs. From here they're changed in Sales.
class SeedSalesTexts < ActiveRecord::Migration[8.1]
  def up
    Sales::Texts.ensure!
    SuperadminTemplates.ensure!(keys: %w[superadmin_sales_reply])
  end

  def down
    ContentTemplate.where(category: "sales").or(ContentTemplate.where(key: "superadmin_sales_reply")).delete_all
    SalesProgram.delete_all
  end
end
