# frozen_string_literal: true

# Ticket sets for a chart (seat charts plan, Part 4; Tim, 2026-12-10).
#
# A set's painted rows (ticket_sets.zone_map) were kept by each ticket
# type's name, so renaming a type in the set dropped its rows. They are kept
# by the type's id from here on.
#
# Each chart has a default ticket set: the first set saved for it with rows
# painted, until another is chosen.
class TicketSetsForAChart < ActiveRecord::Migration[8.1]
  class SetRow < ActiveRecord::Base
    self.table_name = "ticket_sets"
  end

  class TypeRow < ActiveRecord::Base
    self.table_name = "ticket_set_types"
  end

  def up
    add_reference :seat_charts, :default_ticket_set, foreign_key: { to_table: :ticket_sets, on_delete: :nullify }, index: true

    SetRow.where.not(zone_map: {}).find_each do |set|
      ids = TypeRow.where(ticket_set_id: set.id, bundle_of_tier_id: nil).order(:position, :id).pluck(:name, :id).reverse.to_h
      owners = set.zone_map["owners"].to_h.filter_map { |name, parts| [ ids[name].to_s, parts ] if ids[name] }.to_h
      good = set.zone_map["good_in"].to_h.filter_map { |name, names| [ ids[name].to_s, Array(names).filter_map { |other| ids[other] } ] if ids[name] }.to_h
      set.update_columns(zone_map: { "owners" => owners, "good_in" => good })
    end

    execute <<~SQL.squish
      UPDATE seat_charts SET default_ticket_set_id = first.id
      FROM (SELECT DISTINCT ON (seat_chart_id) id, seat_chart_id FROM ticket_sets
            WHERE seat_chart_id IS NOT NULL AND zone_map -> 'owners' <> '{}'::jsonb AND zone_map ? 'owners'
            ORDER BY seat_chart_id, id) first
      WHERE first.seat_chart_id = seat_charts.id
    SQL
  end

  def down
    SetRow.where.not(zone_map: {}).find_each do |set|
      names = TypeRow.where(ticket_set_id: set.id).pluck(:id, :name).to_h { |id, name| [ id.to_s, name ] }
      owners = set.zone_map["owners"].to_h.filter_map { |id, parts| [ names[id], parts ] if names[id] }.to_h
      good = set.zone_map["good_in"].to_h.filter_map { |id, others| [ names[id], Array(others).filter_map { |other| names[other.to_s] } ] if names[id] }.to_h
      set.update_columns(zone_map: { "owners" => owners, "good_in" => good })
    end
    remove_reference :seat_charts, :default_ticket_set, foreign_key: { to_table: :ticket_sets }, index: true
  end
end
