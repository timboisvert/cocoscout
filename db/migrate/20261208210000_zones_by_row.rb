# frozen_string_literal: true

# A ticket type's zone can be some rows of a section, not only the whole
# section (Tim, 2026-12-08: prices are painted onto the room; "Premium:
# Orchestra, rows A to C"). No rows named means every row, as before. A
# lower price (Student, Senior) owns no seats: it is good in the zones of
# the ticket types it names.
class ZonesByRow < ActiveRecord::Migration[8.1]
  def change
    add_column :ticket_tier_zones, :row_labels, :string, array: true, default: [], null: false
    add_column :ticket_tiers, :good_in_tier_ids, :bigint, array: true, default: [], null: false
  end
end
