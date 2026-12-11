# frozen_string_literal: true

# Stipends (Tim, 2026-12-11; canvas https://claude.ai/artifact/D6MEeB99yMEiPsK7UyTkAZ):
# a fixed amount paid to someone on staff on a schedule, for work agreed on.
#
# The organization turns them on in Staffing settings → Stipends, and its
# rules (stipend_rules) say, for each choice, which options it offers and
# which is the default (StipendRules). Each stipend keeps its own terms; a
# change to the rules is for stipends set up afterward.
#
# One stipend_payments row per pay day: what it covers, its amount, its
# report, and whether it was skipped or paid another way. Once on a payout
# run it is the source of a PayoutContribution (category staffing).
class Stipends < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :stipends_enabled, :boolean, null: false, default: false
    add_column :organizations, :stipend_rules, :jsonb, null: false, default: {}

    create_table :stipends do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.string :title, null: false
      t.text :work_description
      t.bigint :amount_cents, null: false
      t.string :frequency, null: false
      t.integer :pay_days, array: true, null: false, default: []
      t.integer :pay_weekday
      t.string :amount_basis, null: false, default: "month"
      t.string :pays_for, null: false, default: "worked"
      t.string :partial, null: false, default: "prorate"
      t.string :report, null: false, default: "note"
      t.boolean :approval_required, null: false, default: true
      t.date :starts_on, null: false
      t.date :ends_on
      t.date :paused_from
      t.date :paused_until
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end

    create_table :stipend_amount_changes do |t|
      t.references :stipend, null: false, foreign_key: true
      t.date :effective_on, null: false
      t.bigint :amount_cents, null: false
      t.string :note
      t.references :changed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index %i[stipend_id effective_on], unique: true
    end

    create_table :stipend_payments do |t|
      t.references :stipend, null: false, foreign_key: true
      t.references :organization, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.string :kind, null: false, default: "pay"
      t.date :period_starts_on, null: false
      t.date :period_ends_on, null: false
      t.date :pay_on, null: false
      t.bigint :amount_cents, null: false
      t.boolean :amount_set_by_hand, null: false, default: false
      t.string :status, null: false, default: "upcoming"
      t.text :note
      t.text :report_note
      t.decimal :report_hours, precision: 6, scale: 2
      t.datetime :report_requested_at
      t.datetime :reported_at
      t.datetime :approved_at
      t.references :approved_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :returned_at
      t.text :return_note
      t.bigint :last_payout_batch_id
      t.datetime :paid_at
      t.datetime :settled_at
      t.references :settled_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index %i[stipend_id kind pay_on], unique: true
      t.index %i[organization_id pay_on]
    end

    reversible do |dir|
      dir.up { StipendTemplates.ensure! }
    end
  end
end
