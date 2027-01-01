# frozen_string_literal: true

# The emails about a monthly donation (1.7, Ticketing::MonthlyGiving).
# Reads content_templates, a table from long before; ensure! adds only the
# templates that are missing.
class SeedMonthlyDonationTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[ticket_gift_monthly_receipt ticket_gift_failed ticket_gift_failed_last ticket_gift_stopped ticket_gift_ended ticket_gift_not_saved].freeze

  def up
    TicketingTemplates.ensure!(keys: KEYS)
  end

  def down; end
end
