# frozen_string_literal: true

# "Remove this payout" (Tim, 2026-11-30): an organization decides a payout
# line won't be paid ("people who are never gonna put their info in"). The
# line stays, at nothing owed, with what it was and who removed it.
class AddRemovalToShowPayoutLineItems < ActiveRecord::Migration[8.0]
  def change
    add_column :show_payout_line_items, :removed_at, :datetime
    add_column :show_payout_line_items, :removed_by_id, :bigint
    add_column :show_payout_line_items, :removed_amount, :decimal, precision: 10, scale: 2
  end
end
