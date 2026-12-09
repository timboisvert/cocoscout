# frozen_string_literal: true

# How a group of tables sells (Tim, 2026-12-09, "All three", chosen "On the
# chart", empty seats "A switch, closed first"): seat by seat as before, to
# one party priced per seat (with a fewest number of people), or the whole
# table for one price. The empty seats at a party's table close for that
# date; the switch opens them again once every other table is taken.
# Tables already on a chart keep selling seat by seat.
class TablesSellToAParty < ActiveRecord::Migration[8.1]
  def change
    add_column :seat_sections, :table_sale, :string, null: false, default: "seats"
    add_column :seat_sections, :party_minimum, :integer
    add_column :seat_sections, :reopen_empty_seats, :boolean, null: false, default: false
  end
end
