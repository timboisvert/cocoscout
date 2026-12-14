# frozen_string_literal: true

# A performer puts their skills in their own order: the first few are the
# ones a producer sees on their profile card. Until now skills were always
# listed by category and then by name, so every skill starts in the place it
# already had, and no page or card changes.
class ProfileSkillsKeepTheirOrder < ActiveRecord::Migration[8.1]
  def up
    add_column :profile_skills, :position, :integer, null: false, default: 0

    execute <<~SQL.squish
      WITH ranked AS (
        SELECT id, row_number() OVER (PARTITION BY profileable_type, profileable_id ORDER BY category, skill_name, id) - 1 AS place
        FROM profile_skills
      )
      UPDATE profile_skills SET position = ranked.place FROM ranked WHERE ranked.id = profile_skills.id
    SQL
  end

  def down
    remove_column :profile_skills, :position
  end
end
