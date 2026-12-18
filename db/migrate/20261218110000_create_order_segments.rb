# frozen_string_literal: true

# A date's running order in segments (Tim, 2026-12-18: "what I think we need
# are segments ... you should be able to change the segment to be timed or
# just sequential"). A segment is a stretch of the order with its own hours,
# and its own answer to whether each act in it has a time. A date with no
# segments is one stretch, as before, and keeps its answer on the date.
# A production's own order has segments too, with names only: a date copies
# them with the order, and hours and times are the date's ("only at the
# show running order level can we add times, call times").
#
# "In order or by times" was a setting of the production that a date could
# override. It is the date's alone now, so each date that took the
# production's answer is given it here. productions.order_by_times stays,
# unread, until a later release drops it.
class CreateOrderSegments < ActiveRecord::Migration[8.1]
  def up
    create_table :order_segments do |t|
      t.references :show, foreign_key: { on_delete: :cascade }
      t.references :production, foreign_key: { on_delete: :cascade }
      t.integer :position, null: false, default: 0
      t.string :name
      t.integer :starts_minute
      t.integer :ends_minute
      t.boolean :own_times, null: false, default: false
      t.timestamps
    end
    add_reference :roles, :order_segment, foreign_key: { on_delete: :nullify }, index: true

    execute <<~SQL.squish
      UPDATE shows SET order_by_times = TRUE
      FROM productions
      WHERE productions.id = shows.production_id AND productions.order_by_times = TRUE AND shows.order_by_times IS NULL
    SQL
  end

  def down
    remove_reference :roles, :order_segment
    drop_table :order_segments
  end
end
