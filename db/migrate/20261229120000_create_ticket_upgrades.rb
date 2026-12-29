# frozen_string_literal: true

# An upgrade waiting to be paid for by card (Tim, 2026-12-28): the buyer is
# emailed an invoice for the difference, and their tickets change to the
# pricier ticket type when it is paid. The row holds what was asked for
# until then.
class CreateTicketUpgrades < ActiveRecord::Migration[8.1]
  def change
    create_table :ticket_upgrades do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :ticket_order, null: false, foreign_key: true
      t.references :to_listing, null: false, foreign_key: { to_table: :ticket_listings }
      t.references :invoice, foreign_key: true
      t.references :ticket_exchange, foreign_key: true
      t.references :created_by, foreign_key: { to_table: :users }
      t.jsonb :ticket_ids, null: false, default: []
      t.jsonb :chosen_tiers, null: false, default: {}
      t.integer :amount_cents, null: false, default: 0
      t.string :status, null: false, default: "waiting"
      t.boolean :email_them, null: false, default: true
      t.boolean :outside_policy, null: false, default: false
      t.string :problem
      t.timestamps
    end
  end
end
