# frozen_string_literal: true

# Contract pay goes to the contractor's organization (Tim, 2026-12-08). A
# withdrawal from a CocoScout balance can go to the bank account the
# organization's owner already has for their own pay, so one person with an
# organization needs one bank account, not two: the withdrawal remembers
# whose it was. And three notices change their words, now that nobody
# chooses where a contract's payments go; they are written over.
class ContractPayGoesToTheOrganization < ActiveRecord::Migration[8.1]
  KEYS = %w[contract_connection_pay_to_balance contract_connection_pay_to_bank contract_share_paid_into_balance].freeze

  def up
    add_reference :balance_withdrawals, :to_person, foreign_key: { to_table: :people }, null: true
    ContractConnectionTemplates.ensure!(keys: KEYS, overwrite: true)
  end

  def down
    remove_reference :balance_withdrawals, :to_person, foreign_key: { to_table: :people }
  end
end
