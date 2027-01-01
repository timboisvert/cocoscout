# frozen_string_literal: true

# The emails about a transferred ticket (1.7 plan §6). Reads
# content_templates, a table from long before; ensure! adds only the
# templates that are missing.
class SeedTicketTransferTemplates < ActiveRecord::Migration[8.1]
  def up = TicketTransferTemplates.ensure!
  def down; end
end
