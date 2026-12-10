# frozen_string_literal: true

# The seat chart as a room you arrange (Tim, 2026-12-08, the redrawn seat
# screens): a section sits where it is dragged, tables have a shape and a
# number in each row, and a chart carries labels that sell nothing (stage,
# bar, entrance). Best available walks the sections in the chart's order,
# top first.
class SeatChartsAreArranged < ActiveRecord::Migration[8.1]
  def up
    add_column :seat_sections, :table_shape, :string, default: "round", null: false
    add_column :seat_sections, :tables_per_row, :integer, default: 4, null: false

    create_table :seat_chart_labels do |t|
      t.references :seat_chart, null: false, foreign_key: true
      t.string :kind, null: false, default: "stage"
      t.string :text, null: false
      t.integer :x, null: false, default: 0
      t.integer :y, null: false, default: 0
      t.integer :width, null: false, default: 0
      t.integer :height, null: false, default: 0
      t.timestamps
    end

    # Every chart drawn so far showed a stage across its top: keep it, as a
    # label that can now be moved or removed.
    execute <<~SQL.squish
      INSERT INTO seat_chart_labels (seat_chart_id, kind, text, x, y, width, height, created_at, updated_at)
      SELECT id, 'stage', 'Stage', 300, 4, 400, 24, NOW(), NOW() FROM seat_charts
    SQL
    # A seat's rank now leads with its section's place in the chart.
    execute <<~SQL.squish
      UPDATE seats SET best_rank = (seats.best_rank % 100000) + seat_sections.position * 100000
      FROM seat_sections WHERE seat_sections.id = seats.seat_section_id
    SQL
  end

  def down
    execute "UPDATE seats SET best_rank = best_rank % 100000"
    drop_table :seat_chart_labels
    remove_column :seat_sections, :tables_per_row
    remove_column :seat_sections, :table_shape
  end
end
