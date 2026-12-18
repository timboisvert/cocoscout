# Whether a running order goes by times, and whether each person has a call
# time of their own, are casting settings: the production's, with a date's own
# (Tim, 2026-12-18). A date's nil uses the production's.
class TimesAndCallsAreCastingSettings < ActiveRecord::Migration[8.1]
  def up
    add_column :productions, :order_by_times, :boolean, default: false, null: false
    add_column :productions, :own_call_times, :boolean, default: false, null: false
    add_column :shows, :own_call_times, :boolean
    change_column_null :shows, :order_by_times, true
    change_column_default :shows, :order_by_times, from: false, to: nil
    execute "UPDATE shows SET order_by_times = NULL WHERE order_by_times = FALSE"
    # A date that already has someone's call keeps showing it
    execute "UPDATE shows SET own_call_times = TRUE WHERE id IN (SELECT show_id FROM cast_call_times)"
  end

  def down
    execute "UPDATE shows SET order_by_times = FALSE WHERE order_by_times IS NULL"
    change_column_default :shows, :order_by_times, from: nil, to: false
    change_column_null :shows, :order_by_times, false
    remove_column :shows, :own_call_times
    remove_column :productions, :own_call_times
    remove_column :productions, :order_by_times
  end
end
