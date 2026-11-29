# frozen_string_literal: true

# Where and when an organization pays one of its sales taxes (Tim,
# 2026-11-28: "each organization should enter which tax it collects"): who
# it is paid to, where they file, their account number, how often, and the
# due day. Keyed by the tax's name on receipts, because a rate that changes
# retires its tax_rates row and the name carries on. reminders_sent notes
# which returns its managers were already notified about.
class CreateSalesTaxSchedules < ActiveRecord::Migration[8.1]
  def change
    create_table :sales_tax_schedules do |t|
      t.references :organization, null: false, foreign_key: true, index: false
      t.string :tax_name, null: false
      t.string :agency_name, null: false
      t.string :filing_url
      t.string :account_number
      t.string :frequency, null: false, default: "monthly"
      t.integer :due_day, null: false, default: 20
      t.string :basis, null: false, default: "sale"
      t.boolean :includes_register, null: false, default: false
      t.integer :reminder_days_before, default: 7
      t.jsonb :reminders_sent, null: false, default: {}
      t.timestamps
    end
    add_index :sales_tax_schedules, %i[organization_id tax_name], unique: true
  end
end
