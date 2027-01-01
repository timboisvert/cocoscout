# frozen_string_literal: true

# Two notifications to an organization's team about a season or pass paid
# over time (a payment missed after three tries, a plan that ended unpaid),
# and the email to a buyer whose held seats' date moved. Reads
# content_templates, a table from long before; ensure! adds only the
# templates that are missing.
class SeedHeldSeatNotices < ActiveRecord::Migration[8.1]
  def up
    TicketSeatPaymentTemplates.ensure!(keys: TicketSeatPaymentTemplates::TEAM_KEYS)
    DateChangeTemplates.ensure!(keys: %w[date_change_buyers_moved_held])
  end

  def down; end
end
