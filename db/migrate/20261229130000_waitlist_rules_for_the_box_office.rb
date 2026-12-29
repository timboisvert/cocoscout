# frozen_string_literal: true

# The waitlist is a Box office setting that a production and a date can
# override (Tim, 2026-12-29: "Should it be a setting in the box office,
# too?"), with three ways to hand out seats that come back: in order, to
# everyone at once, or by hand (WaitlistRules). A production that had its
# waitlist on keeps it, in order, with the 30 minutes an offer held.
#
# production_ticketings.waitlist is no longer read; it stays until a later
# release, since migrations run while the old code still serves.
class WaitlistRulesForTheBoxOffice < ActiveRecord::Migration[8.1]
  def up
    add_column :ticketing_profiles, :waitlist_rules, :jsonb, null: false, default: {}
    add_column :production_ticketings, :waitlist_rules, :jsonb
    add_column :ticket_listings, :waitlist_rules, :jsonb
    # When this date's line was last told that seats came back.
    add_column :ticket_listings, :waitlist_told_at, :datetime
    execute %(UPDATE production_ticketings SET waitlist_rules = '{"enabled": true, "way": "order", "hold_minutes": 30}' WHERE waitlist = TRUE)
    TicketingTemplates.ensure!(keys: %w[ticket_waitlist_joined ticket_waitlist_offer], overwrite: true)
    TicketingTemplates.ensure!(keys: %w[ticket_waitlist_seats_back ticketing_waitlist_seats])
  end

  def down
    remove_column :ticket_listings, :waitlist_told_at
    remove_column :ticket_listings, :waitlist_rules
    remove_column :production_ticketings, :waitlist_rules
    remove_column :ticketing_profiles, :waitlist_rules
  end
end
