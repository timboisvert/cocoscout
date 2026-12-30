# frozen_string_literal: true

# Change this comp (Tim, 2026-12-30): a manager may add seats to a full
# ticket type, or let one date hold more people than its room, for one comp.
# The date remembers the places it holds past its room, and the comp
# remembers the seats added for it, so they go away with it.
class SeatsAddedForAComp < ActiveRecord::Migration[8.1]
  def change
    add_column :ticket_listings, :extra_places, :integer, null: false, default: 0
    add_column :ticket_orders, :comp_added_seats, :jsonb, null: false, default: {}
  end
end
