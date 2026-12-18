# frozen_string_literal: true

# A day on which a person changed their profile, and the parts they changed
# (ProfileEditDay), so superadmin's Profiles page can say who is using
# profiles and how that grows (Tim, 2026-12-18). From here on the profile
# editor records each save. The days before are filled in from what people
# added and still have: a headshot, résumé, video, skill, credit, training
# entry, link, or a show of their own, each on the day it was added. A change
# to something already there, a removal, and a change to the bio were never
# recorded, so those days hold "saves: 0" and the page says so.
class CreateProfileEditDays < ActiveRecord::Migration[8.1]
  # The lists are here, since the app's own will change.
  ADDED = {
    "headshots" => [ "profile_headshots", "profileable_id", "profileable_type = 'Person'" ],
    "resumes" => [ "profile_resumes", "profileable_id", "profileable_type = 'Person'" ],
    "skills" => [ "profile_skills", "profileable_id", "profileable_type = 'Person'" ],
    "videos" => [ "profile_videos", "profileable_id", "profileable_type = 'Person'" ],
    "credits" => [ "performance_credits", "profileable_id", "profileable_type = 'Person'" ],
    "training" => [ "training_credits", "person_id", "TRUE" ],
    "links" => [ "socials", "sociable_id", "sociable_type = 'Person'" ],
    "shows" => [ "outside_show_people", "person_id", "TRUE" ]
  }.freeze

  def up
    create_table :profile_edit_days do |t|
      t.references :person, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.date :day, null: false
      t.string :sections, array: true, null: false, default: []
      t.integer :saves, null: false, default: 0
      t.timestamps
      t.index %i[person_id day], unique: true
      t.index :day
    end

    added = ADDED.map do |section, (table, owner, only)|
      "SELECT #{owner} AS person_id, (created_at AT TIME ZONE 'UTC' AT TIME ZONE 'America/Chicago')::date AS day, '#{section}' AS section FROM #{table} WHERE #{only}"
    end.join(" UNION ")
    execute <<~SQL.squish
      INSERT INTO profile_edit_days (person_id, day, sections, saves, created_at, updated_at)
      SELECT added.person_id, added.day, array_agg(DISTINCT added.section ORDER BY added.section), 0, now(), now()
      FROM (#{added}) added
      JOIN people ON people.id = added.person_id
      GROUP BY added.person_id, added.day
    SQL
  end

  def down
    drop_table :profile_edit_days
  end
end
