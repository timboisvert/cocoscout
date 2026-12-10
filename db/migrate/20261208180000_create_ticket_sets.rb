# frozen_string_literal: true

# Ticket sets (Tim, 2026-12-08): the ticket types an organization sells the
# same way again and again, saved under a name ("A: General and VIP": 44
# General, 12 VIP Front Row), with a room when the set is for one. A
# production's Tickets tab and a contract's Tickets step start from a set;
# the rows are copied, never linked, and the production remembers which set
# it started from.
class CreateTicketSets < ActiveRecord::Migration[8.1]
  def change
    create_table :ticket_sets do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :location_space, foreign_key: { on_delete: :nullify }
      t.string :name, null: false
      t.timestamps
      t.index "organization_id, lower((name)::text)", unique: true, name: "index_ticket_sets_one_name_per_organization"
    end

    # One ticket type in a set: what a ticket type holds (TicketTier), with
    # a price that can be left empty, to be entered for each production.
    create_table :ticket_set_types do |t|
      t.references :ticket_set, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.string :description
      t.integer :price_cents
      t.integer :quantity
      t.integer :position, null: false, default: 0
      t.integer :admits, null: false, default: 1
      t.bigint :bundle_of_tier_id
      t.string :sells_at, null: false, default: "everywhere"
      t.timestamps
      t.index :bundle_of_tier_id
    end
    add_foreign_key :ticket_set_types, :ticket_set_types, column: :bundle_of_tier_id, on_delete: :cascade

    add_reference :production_ticketings, :ticket_set, foreign_key: { on_delete: :nullify }
  end
end
