# frozen_string_literal: true

# Refund on a membership, all or part (the 1.7 plan's "Fix on main first"
# item 5): one row a refund, since a membership can be refunded more than
# once, a part at a time.
class CreateTicketMembershipRefunds < ActiveRecord::Migration[8.1]
  def change
    create_table :ticket_membership_refunds do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :ticket_membership, null: false, foreign_key: true
      t.references :refunded_by, foreign_key: { to_table: :users }
      t.integer :amount_cents, null: false, default: 0
      t.integer :platform_fee_waived_cents, null: false, default: 0
      t.integer :org_debit_cents, null: false, default: 0
      t.string :status, null: false, default: "pending"
      t.string :stripe_refund_id
      t.string :error
      t.timestamps
    end
    add_index :ticket_membership_refunds, :stripe_refund_id
  end
end
