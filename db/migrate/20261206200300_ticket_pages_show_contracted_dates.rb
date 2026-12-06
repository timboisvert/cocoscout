# frozen_string_literal: true

# Newsletters, step 2 (Tim, 2026-12-06): an organization's ticket page lists
# its dates under contract with other organizations, each saying who sells
# it. For an organization with no box office of its own, that is the whole
# page.
#
#   ticketing_profiles.contract_dates           the switch, on to start
#   ticketing_profiles.contract_dates_left_off  the contracts left off the
#                                               page (their ids), one tick
#                                               per show
#
# The words of the Follow box's confirming email and of its two messages are
# seeded templates, and so is the one notification the pass sends
# (NewslettersPass).
class TicketPagesShowContractedDates < ActiveRecord::Migration[8.1]
  KEYS = %w[ticket_page_follow_confirm ticket_page_follow_already ticket_page_follow_sent ticket_page_follow_done ticket_page_ready].freeze

  def up
    add_column :ticketing_profiles, :contract_dates, :boolean, default: true, null: false
    add_column :ticketing_profiles, :contract_dates_left_off, :jsonb, default: [], null: false
    FollowerTemplates.ensure!(keys: KEYS)
  end

  def down
    remove_column :ticketing_profiles, :contract_dates_left_off
    remove_column :ticketing_profiles, :contract_dates
    ContentTemplate.where(key: KEYS).delete_all
  end
end
