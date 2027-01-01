# frozen_string_literal: true

# The emails about renewing on the card and paying monthly (1.7). Reads
# content_templates, a table from long before; ensure! adds only the
# templates that are missing.
class SeedPlanPaymentTemplates < ActiveRecord::Migration[8.1]
  KEYS = %w[ticket_plan_reminder ticket_plan_renewal_receipt ticket_plan_monthly_receipt ticket_plan_failed ticket_plan_failed_last
            ticket_plan_stopped ticket_plan_ended ticket_plan_not_saved].freeze

  def up
    TicketingTemplates.ensure!(keys: KEYS)
    # The welcome now sends members to Your account to sign in.
    TicketingTemplates.ensure!(keys: %w[ticket_membership_welcome], overwrite: true)
  end

  def down; end
end
