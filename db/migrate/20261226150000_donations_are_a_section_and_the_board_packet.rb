# frozen_string_literal: true

# Donations is a section of its own on the team's grid (1.6, Nonprofits),
# so a Fundraising role can run donations without the rest of Ticketing or
# Money. Everyone whose access is a grid keeps what they had: Donations at
# the level they have Ticketing, and whoever has Books reads or changes it
# as they do Books (a fund is money in Books).
#
# And the pages a nonprofit ticks for its board packet, kept for next month.
class DonationsAreASectionAndTheBoardPacket < ActiveRecord::Migration[8.1]
  def up
    add_column :nonprofit_profiles, :board_packet_pages, :jsonb

    execute <<~SQL.squish
      UPDATE organization_roles
      SET module_grants = module_grants || jsonb_build_object('donations',
        CASE
          WHEN module_grants->>'ticketing' = 'manage' OR module_grants->>'books' = 'manage' THEN 'manage'
          WHEN module_grants->>'ticketing' = 'view' OR module_grants->>'books' = 'view' THEN 'view'
          ELSE 'none'
        END)
      WHERE module_grants <> '{}'::jsonb AND NOT (module_grants ? 'donations')
    SQL
  end

  def down
    remove_column :nonprofit_profiles, :board_packet_pages
    execute "UPDATE organization_roles SET module_grants = module_grants - 'donations' WHERE module_grants ? 'donations'"
  end
end
