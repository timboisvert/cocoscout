# frozen_string_literal: true

# A performer's own profile, as they edit it ("My profile"): full screen,
# with its sections at real addresses listed down the left of the page like
# a settings page's, and each section a name on the page with cards under it.
module ProfileEditorHelper
  # In the order the public profile shows them.
  SECTIONS = [
    [ "overview", "Overview" ], [ "about", "About you" ], [ "headshots", "Headshots" ], [ "links", "Links" ],
    [ "videos", "Videos" ], [ "credits", "Credits" ], [ "training", "Training" ], [ "skills", "Skills" ],
    [ "resumes", "Résumés" ], [ "groups", "Groups" ]
  ].freeze

  SECTION_KEYS = SECTIONS.map(&:first).freeze

  # A card in the editor: each section is a name on the page and cards
  # under it, never one box holding boxes.
  def profile_card_class(extra = nil)
    [ "bg-white border border-gray-200 rounded-lg", extra ].compact.join(" ")
  end

  # A section of this profile's editor. The account's main profile is at
  # /profile; another of its profiles is at /profile/:id.
  def profile_editor_path(person, section = nil)
    section = nil if section.blank? || section.to_s == "overview"
    if person.id == Current.user&.primary_person&.id
      section ? profile_section_path(section) : profile_path
    else
      section ? edit_profile_section_path(person, section) : edit_profile_path(person)
    end
  end

  # The list down the left (shared/section_list), and the phone's row and sheet (shared/section_picker).
  def profile_editor_sections(person)
    SECTIONS.filter_map do |key, label|
      next if key == "groups" && !profile_in_a_group?(person)

      { key: key, label: label, path: profile_editor_path(person, key) }
    end
  end

  # Groups is a section only for someone who is in one, the way the app's
  # menu lists My Groups: nobody else has anything to do there.
  def profile_in_a_group?(person)
    person.groups.active.exists?
  end
end
