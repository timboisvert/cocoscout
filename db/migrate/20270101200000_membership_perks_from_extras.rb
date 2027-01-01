# frozen_string_literal: true

# 1.7, Memberships → Perks (the plan's §7, "Records"): the organization's
# own perks become one list for every level. Until now each level held them
# as lines of text (ticket_membership_levels.extras). This makes a perk from
# each distinct line of every level's extras, in the order they first
# appear, and joins it to the levels that had it.
#
# extras itself stays, and is dropped in a later release: migrations run
# while the old code still serves. What a member was promised is untouched
# (ticket_memberships.perks keeps their own perks by name).
class MembershipPerksFromExtras < ActiveRecord::Migration[8.1]
  class Level < ActiveRecord::Base
    self.table_name = "ticket_membership_levels"
  end

  class Perk < ActiveRecord::Base
    self.table_name = "ticket_membership_perks"
  end

  class LevelPerk < ActiveRecord::Base
    self.table_name = "ticket_membership_level_perks"
  end

  def up
    Level.where.not(extras: [ nil, "" ]).order(:organization_id, :position, :id).group_by(&:organization_id).each do |organization_id, levels|
      perks = Perk.where(organization_id: organization_id).order(:position, :id).index_by { |perk| perk.name.downcase }
      position = perks.values.map(&:position).max.to_i
      levels.each do |level|
        level.extras.to_s.lines.map(&:squish).reject(&:blank?).uniq { |line| line.downcase }.each do |line|
          perk = perks[line.downcase] ||= Perk.create!(organization_id: organization_id, name: line.first(200), position: (position += 1))
          LevelPerk.find_or_create_by!(ticket_membership_level_id: level.id, ticket_membership_perk_id: perk.id)
        end
      end
    end
  end

  # The lines are still on each level's extras.
  def down
    LevelPerk.delete_all
    Perk.delete_all
  end
end
