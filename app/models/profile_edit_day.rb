# frozen_string_literal: true

# A day on which a person changed their profile, and the parts they changed:
# what superadmin's Profiles page counts (ProfileUsageReport). The profile
# editor records each save (ProfileEditTracking). Days before 2026-12-18
# were filled in from what people had added, and hold saves: 0.
class ProfileEditDay < ApplicationRecord
  # The day recording began; the days before it are the filled-in ones.
  RECORDED_FROM = Date.new(2026, 12, 18)

  # A part of a profile, in the words the page uses.
  SECTIONS = {
    "about" => "About you", "headshots" => "Headshots", "links" => "Links", "shows" => "Upcoming shows",
    "videos" => "Reel and clips", "credits" => "Credits", "training" => "Training", "skills" => "Skills",
    "resumes" => "Résumés", "visibility" => "What the public profile shows", "switch" => "Public profile on or off",
    "address" => "Address"
  }.freeze

  belongs_to :person

  # One more save by this person today, in this part of their profile.
  def self.record!(person, section, day: Date.current)
    section = section.to_s.presence_in(SECTIONS.keys) || "about"
    connection.exec_query(sanitize_sql_array([ <<~SQL.squish, person.id, day, section ]))
      INSERT INTO profile_edit_days (person_id, day, sections, saves, created_at, updated_at)
      VALUES (?, ?, ARRAY[?]::varchar[], 1, now(), now())
      ON CONFLICT (person_id, day) DO UPDATE SET
        saves = profile_edit_days.saves + 1,
        sections = (SELECT array_agg(DISTINCT part ORDER BY part) FROM unnest(profile_edit_days.sections || EXCLUDED.sections) part),
        updated_at = now()
    SQL
  end

  def section_names = sections.filter_map { |key| SECTIONS[key] }
end
