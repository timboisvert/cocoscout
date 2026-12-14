# frozen_string_literal: true

# Where each disputed charge stands at Stripe (Tim, 2026-12-14: he answered
# a dispute and Ticketing kept saying "Respond in Stripe", with no way to
# clear it). Until now a dispute was only its money out of the balance
# (the ticket_dispute cash entry), so nothing knew whether it still needed a
# response, was with the bank, or was lost. One row per Stripe dispute, on
# whatever was bought: a ticket order, a pass, a membership, a donation, or
# a course registration.
class CreateChargeDisputes < ActiveRecord::Migration[8.1]
  def change
    create_table :charge_disputes do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :source, polymorphic: true, null: false
      t.string :stripe_dispute_id, null: false
      t.string :status, null: false
      t.string :reason
      t.integer :amount_cents
      t.datetime :evidence_due_by
      t.datetime :checked_at
      t.timestamps
    end
    add_index :charge_disputes, :stripe_dispute_id, unique: true
  end
end
