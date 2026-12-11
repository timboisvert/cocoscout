# frozen_string_literal: true

# Each room has one default chart (Tim, 2026-12-10): the chart it sells
# seats on when it sells by the seat, and the one a production means by
# "the room's default chart". Until now a room's chart was set only while
# the room sold seats. Plain SQL: no app code runs here.
class RoomsHaveADefaultChart < ActiveRecord::Migration[8.1]
  def up
    # A room that said seats with no chart has sold by count all along.
    execute "UPDATE room_ticketing_settings SET seating_mode = 'general' WHERE seating_mode <> 'general' AND default_seat_chart_id IS NULL"
    # A room with charts and no default: the first one drawn.
    execute <<~SQL.squish
      UPDATE room_ticketing_settings s SET default_seat_chart_id = c.id
      FROM (SELECT DISTINCT ON (location_space_id) id, location_space_id FROM seat_charts WHERE status = 'active' ORDER BY location_space_id, id) c
      WHERE s.default_seat_chart_id IS NULL AND c.location_space_id = s.location_space_id
    SQL
    # A room with charts whose card was never saved has no row yet.
    execute <<~SQL.squish
      INSERT INTO room_ticketing_settings (organization_id, location_space_id, seating_mode, default_seat_chart_id, created_at, updated_at)
      SELECT DISTINCT ON (c.location_space_id) c.organization_id, c.location_space_id, 'general', c.id, NOW(), NOW()
      FROM seat_charts c
      WHERE c.status = 'active' AND NOT EXISTS (SELECT 1 FROM room_ticketing_settings s WHERE s.location_space_id = c.location_space_id)
      ORDER BY c.location_space_id, c.id
    SQL
  end

  def down; end
end
