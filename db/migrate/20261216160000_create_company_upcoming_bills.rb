# frozen_string_literal: true

# Bills about to leave the company's bank, for "must move" on superadmin
# Finances: ones added by hand, and corrections to the ones carried forward
# from each monthly vendor's last bill (CompanyUpcomingBills).
class CreateCompanyUpcomingBills < ActiveRecord::Migration[8.1]
  def change
    create_table :company_upcoming_bills do |t|
      t.string :vendor, null: false
      t.bigint :amount_cents, null: false
      t.date :due_on, null: false
      t.references :expected_from, foreign_key: { to_table: :company_expenses, on_delete: :cascade }, index: false
      t.date :expected_on
      t.datetime :removed_at
      t.timestamps
    end
    add_index :company_upcoming_bills, %i[expected_from_id expected_on], unique: true, name: "index_company_upcoming_bills_on_expected"
  end
end
