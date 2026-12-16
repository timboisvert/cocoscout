# frozen_string_literal: true

# A performer's own profile, as they edit it ("My Profile"): full screen,
# with its sections at real addresses listed down the left of the page like
# a settings page's, and each section a name on the page with cards under it.
module ProfileEditorHelper
  # In the order the public profile shows them.
  SECTIONS = [
    [ "overview", "Overview" ], [ "about", "About you" ], [ "headshots", "Headshots" ], [ "links", "Links" ], [ "shows", "Upcoming shows" ],
    [ "videos", "Reel and clips" ], [ "credits", "Credits" ], [ "training", "Training" ], [ "skills", "Skills" ],
    [ "resumes", "Résumés" ], [ "post", "My shows this month" ]
  ].freeze

  SECTION_KEYS = SECTIONS.map(&:first).freeze

  # A card in the editor: each section is a name on the page and cards
  # under it, never one box holding boxes.
  def profile_card_class(extra = nil)
    [ "bg-white border border-gray-200 rounded-lg", extra ].compact.join(" ")
  end

  # A section of this profile's editor. The account's main profile is at
  # /profile; another of its profiles is at /profile/:id.
  # How often a public profile's address can be changed, in words ("once a year").
  def profile_address_change_limit
    days = YAML.load_file(Rails.root.join("config", "profile_settings.yml"))["url_change_cooldown_days"].to_i
    days == 365 ? "once a year" : "once every #{pluralize(days, 'day')}"
  end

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
    SECTIONS.map { |key, label| { key: key, label: label, path: profile_editor_path(person, key) } }
  end

  def shows_to_skip_words(entries) = entries.one? ? "Skip this one" : "Skip all of these"
end
