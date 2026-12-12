# frozen_string_literal: true

# The contractor's side is notified when the organization moves, cancels,
# removes, or brings back one of the dates on a signed contract (Tim,
# 2026-12-11: "Yes, add it"). Each change waits here until its batch is sent
# as one notification per contract (ContractDateNotices), and the words are
# a seeded template.
class NotifyContractorsOfDateChanges < ActiveRecord::Migration[8.1]
  def up
    create_table :contract_date_notices do |t|
      t.references :organization, null: false, foreign_key: { on_delete: :cascade }
      t.references :contract, null: false, foreign_key: { on_delete: :cascade }
      t.references :show, foreign_key: { on_delete: :nullify }
      t.references :changed_by_user, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :batch, null: false
      t.string :kind, null: false
      t.datetime :was_starts_at, null: false
      t.datetime :now_starts_at
      t.datetime :notified_at
      t.timestamps
    end
    add_index :contract_date_notices, %i[batch notified_at]

    ::ContractDateNotices.ensure!
  end

  def down
    drop_table :contract_date_notices
  end
end
