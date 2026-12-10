# frozen_string_literal: true

# Two things a production's seating keeps (Tim, 2026-12-08, the redrawn seat
# screens): a ticket set remembers the rows each of its types covers on a
# chart, so the next production in that room starts painted; and seats can be
# held on every date of a production (house seats, let go some hours before
# each show).
#
# Renumbered from 20261208230000 on 2026-12-09: main's
# ContractPayGoesToTheOrganization took that version the same day and is
# deployed, so a database that had run main's never ran this one.
class SavedPricesAndSeatsHeldOnEveryDate < ActiveRecord::Migration[8.1]
  def change
    add_reference :ticket_sets, :seat_chart, foreign_key: { on_delete: :nullify }, index: true
    add_column :ticket_sets, :zone_map, :jsonb, default: {}, null: false

    create_table :production_seat_holds do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :production_ticketing, null: false, foreign_key: { on_delete: :cascade }
      t.references :seat_chart, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.string :kind, null: false, default: "house"
      t.bigint :seat_ids, array: true, null: false, default: []
      t.integer :release_hours_before
      t.bigint :created_by_id
      t.timestamps
    end
  end
end
