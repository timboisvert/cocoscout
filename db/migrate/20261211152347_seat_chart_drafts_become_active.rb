# frozen_string_literal: true

# A seat chart no longer starts as a draft (Tim, 2026-12-10: drop the draft
# step): it can be chosen as soon as it is drawn. Every draft becomes
# active, which is all "draft" ever kept it from being called.
class SeatChartDraftsBecomeActive < ActiveRecord::Migration[8.1]
  def up
    execute "UPDATE seat_charts SET status = 'active' WHERE status = 'draft'"
    change_column_default :seat_charts, :status, from: "draft", to: "active"
  end

  def down
    change_column_default :seat_charts, :status, from: "active", to: "draft"
  end
end
