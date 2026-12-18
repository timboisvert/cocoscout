# A date's order is numbered, or it goes by times: the times replace the
# numbers and the spots sort by when they start (Tim, 2026-12-18).
class ADateOrdersByTimes < ActiveRecord::Migration[8.1]
  def change
    add_column :shows, :order_by_times, :boolean, default: false, null: false
  end
end
