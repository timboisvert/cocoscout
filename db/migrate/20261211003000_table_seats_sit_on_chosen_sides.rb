# frozen_string_literal: true

# Where the seats are in relation to a table (Tim, 2026-12-10): the sides of
# each table in a group that have seats, as the room is drawn ("top bottom").
# Empty is the shape's usual: all the way around a round or a square table,
# the two long sides of a long one. A column only, so no app code runs.
class TableSeatsSitOnChosenSides < ActiveRecord::Migration[8.1]
  def change
    add_column :seat_sections, :table_sides, :string
  end
end
