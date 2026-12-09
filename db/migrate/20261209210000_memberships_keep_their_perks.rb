# frozen_string_literal: true

# A member keeps the perks they joined with until their membership ends
# (Tim, 2026-12-09, the redrawn memberships page: "A level with members
# keeps its perks for them until their year ends"). Each membership carries
# its own copy; a renewal takes the level's perks as they are that day.
# Plain SQL: no app code runs here.
class MembershipsKeepTheirPerks < ActiveRecord::Migration[8.0]
  def up
    add_column :ticket_memberships, :perks, :jsonb, default: {}, null: false
    execute <<~SQL.squish
      UPDATE ticket_memberships AS m
      SET perks = jsonb_build_object(
        'discount_percent', l.discount_percent, 'presale_days', l.presale_days, 'free_exchanges', l.free_exchanges,
        'better_seats', l.better_seats, 'section_upgrade', l.section_upgrade, 'extras', COALESCE(l.extras, ''))
      FROM ticket_membership_levels AS l
      WHERE l.id = m.ticket_membership_level_id
    SQL
  end

  def down
    remove_column :ticket_memberships, :perks
  end
end
