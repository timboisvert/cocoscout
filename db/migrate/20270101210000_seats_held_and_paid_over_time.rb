# frozen_string_literal: true

# 1.7, a season or a multi-show pass paid over time (the plan's §7): what a
# payment gave back, and a pass's credits arriving a share with each payment.
class SeatsHeldAndPaidOverTime < ActiveRecord::Migration[8.1]
  def change
    change_table :ticket_plan_payments, bulk: true do |t|
      # Everything refunded from this charge, whoever asked for it.
      t.integer :refunded_cents, default: 0, null: false
      # What went back when the plan ended unpaid, and what the
      # organization's balance gave up for it.
      t.integer :ended_refund_cents, default: 0, null: false
      t.integer :ended_org_debit_cents, default: 0, null: false
      t.jsonb   :stripe_refund_ids, default: [], null: false
    end
    # The credits a holder has paid for so far; nil is all of them.
    add_column :ticket_pass_holdings, :credits_arrived, :integer
  end
end
