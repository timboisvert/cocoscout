# frozen_string_literal: true

# The seat chart designer (Tim, 2026-12-10: "The chart is meant to be
# realistic ... I need to have a lot more control"): a section can be
# turned and curved, a table is a record of its own that can be moved and
# turned, a seat can sit anywhere, and a label is a shape with a size.
#
# Every seat keeps the place it has: nothing here writes a seat's x or y
# (their type widens to take fractions, the values are the same). Each
# table top the layout computes today becomes a seat_tables row.
# `bin/rails seat_charts:fingerprint` before and after must print the same.
class SeatChartsCanBeDesigned < ActiveRecord::Migration[8.1]
  KEY = { default: -> { "gen_random_uuid()" }, null: false }.freeze

  def up
    add_column :seat_charts, :designed_at, :datetime

    add_column :seat_sections, :key, :uuid, **KEY
    add_column :seat_sections, :rotation, :float, default: 0, null: false
    add_column :seat_sections, :curve, :float, default: 0, null: false
    add_column :seat_sections, :around_label_key, :uuid
    add_column :seat_sections, :seat_pitch, :float
    add_column :seat_sections, :row_pitch, :float
    add_column :seat_sections, :numbering, :jsonb, default: {}, null: false
    add_column :seat_sections, :row_counts, :jsonb
    add_column :seat_sections, :arrangement, :jsonb, default: {}, null: false
    %i[x y width height].each { |column| change_column :seat_sections, column, :float, default: 0, null: false }
    add_index :seat_sections, %i[seat_chart_id key], unique: true

    add_column :seats, :key, :uuid, **KEY
    add_column :seats, :hand, :boolean, default: false, null: false
    %i[x y].each { |column| change_column :seats, column, :float, default: 0, null: false }
    add_index :seats, %i[seat_section_id key], unique: true

    add_column :seat_chart_labels, :key, :uuid, **KEY
    add_column :seat_chart_labels, :rotation, :float, default: 0, null: false
    add_column :seat_chart_labels, :shape, :string
    %i[x y width height].each { |column| change_column :seat_chart_labels, column, :float, default: 0, null: false }
    add_index :seat_chart_labels, %i[seat_chart_id key], unique: true

    create_table :seat_tables do |t|
      t.references :seat_section, null: false, foreign_key: true
      t.uuid :key, **KEY
      t.string :label, null: false
      t.float :x, default: 0, null: false
      t.float :y, default: 0, null: false
      t.float :rotation, default: 0, null: false
      t.string :shape, default: "round", null: false
      t.float :width, default: 0, null: false
      t.float :height, default: 0, null: false
      t.string :sides
      t.boolean :hand, default: false, null: false
      t.timestamps
      t.index %i[seat_section_id label], unique: true
      t.index %i[seat_section_id key], unique: true
    end

    SeatSection.reset_column_information
    Seat.reset_column_information
    SeatTable.reset_column_information
    Ticketing::ChartCarryOver.run!
  end

  def down
    drop_table :seat_tables
    remove_column :seat_chart_labels, :shape
    remove_column :seat_chart_labels, :rotation
    remove_column :seat_chart_labels, :key
    %i[x y width height].each { |column| change_column :seat_chart_labels, column, :integer, default: 0, null: false }
    remove_column :seats, :hand
    remove_column :seats, :key
    %i[x y].each { |column| change_column :seats, column, :integer, default: 0, null: false }
    %i[arrangement row_counts numbering row_pitch seat_pitch around_label_key curve rotation key].each { |column| remove_column :seat_sections, column }
    %i[x y width height].each { |column| change_column :seat_sections, column, :integer, default: 0, null: false }
    remove_column :seat_charts, :designed_at
  end
end
