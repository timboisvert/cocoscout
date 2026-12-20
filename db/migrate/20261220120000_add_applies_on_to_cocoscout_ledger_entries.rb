# frozen_string_literal: true

# Finances counts each dollar in the month it's for, not the day it moved
# (Tim, 2026-12-20): a ticket's fee in its show's month, a course's in its
# first session's, a membership's in the month it starts. occurred_at stays
# the day it happened (the ledger still matches Stripe); applies_on is the
# day it's for. A bill for a year (covers_months 12) is spread over them.
class AddAppliesOnToCocoscoutLedgerEntries < ActiveRecord::Migration[8.1]
  def up
    add_column :cocoscout_ledger_entries, :applies_on, :date
    add_column :company_expenses, :covers_months, :integer, null: false, default: 1

    zone = connection.quote(Time.zone.tzinfo.name)
    execute "UPDATE cocoscout_ledger_entries SET applies_on = (occurred_at AT TIME ZONE 'UTC' AT TIME ZONE #{zone})::date"

    # Then each sale's own day, read from the record it came from.
    CocoScoutLedgerEntry.reset_column_information
    CocoScoutLedgerEntry.where(source_type: CocoScoutLedgerPoster::DATED_SOURCES).distinct.pluck(:source_type, :source_id).each do |type, id|
      record = type.constantize.find_by(id: id)
      day = record && CocoScoutLedgerPoster.applies_on_for(record)
      CocoScoutLedgerEntry.where(source_type: type, source_id: id).update_all(applies_on: day) if day
    end

    change_column_null :cocoscout_ledger_entries, :applies_on, false
    add_index :cocoscout_ledger_entries, :applies_on
  end

  def down
    remove_column :cocoscout_ledger_entries, :applies_on
    remove_column :company_expenses, :covers_months
  end
end
