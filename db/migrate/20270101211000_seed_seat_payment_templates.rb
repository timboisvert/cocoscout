# frozen_string_literal: true

# The emails about a season or a multi-show pass paid over time (1.7 plan
# §7). Reads content_templates, a table from long before; ensure! adds only
# the templates that are missing.
class SeedSeatPaymentTemplates < ActiveRecord::Migration[8.1]
  def up = TicketSeatPaymentTemplates.ensure!
  def down; end
end
