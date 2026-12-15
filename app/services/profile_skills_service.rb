# frozen_string_literal: true

# The skills a performer can choose for their profile, by category
# (config/profile_skills.yml), and the names suggested for the sections of
# their credits. The list was reviewed on 2026-12-14.
class ProfileSkillsService
  # Each category's words. Some keys are older than their names: a key is
  # what a performer's saved skill is filed under, so it stays when its
  # category is renamed.
  CATEGORY_NAMES = {
    "comedy_styles" => "Comedy, improv, and hosting", "acting_on_camera" => "Acting and on-camera",
    "accents_dialects" => "Accents and dialects", "singing" => "Singing", "voice_types" => "Vocal range",
    "voice_work" => "Voice work", "dance_styles" => "Dance", "musical_instruments" => "Musical instruments and music",
    "technical_skills" => "Physical theater and puppetry", "circus_physical" => "Circus and aerial",
    "combat_movement" => "Combat, stunts, and martial arts", "languages" => "Languages",
    "magic_illusion" => "Magic and variety", "writing_creation" => "Writing and creation",
    "sports_outdoors" => "Sports, outdoors, and driving", "special_skills" => "Practical skills"
  }.freeze

  # A line under a category's skills in the editor, where one helps.
  CATEGORY_HINTS = {
    "accents_dialects" => "Choose only the accents you can keep up through a whole scene."
  }.freeze

  # Names for the sections of a performer's credits. The first few are the
  # ones offered, so the kinds of work most of our performers do come first.
  SUGGESTED_SECTIONS = [
    "Stand-Up Comedy", "Improv", "Sketch Comedy", "Live Events / Hosting", "Theater", "Musical Theater", "Film", "Television",
    "Digital / Web Series", "Commercials", "Print / Modeling", "Voiceover and Audio", "Animation", "Video Games", "Podcast",
    "Dance", "Opera", "Live Music / Concerts", "Circus and Variety", "Magic", "Drag", "Burlesque and Cabaret",
    "Corporate / Industrial", "Motion Capture"
  ].freeze

  # What the suggestions were called before the review, and the one that
  # stands for each now: a performer with a "Theatre" section is not
  # offered "Theater" as well.
  SECTIONS_BEFORE = {
    "theatre" => "Theater", "musical theatre" => "Musical Theater", "web series" => "Digital / Web Series",
    "new media" => "Digital / Web Series", "voice-over" => "Voiceover and Audio", "music/concerts" => "Live Music / Concerts",
    "circus arts" => "Circus and Variety", "burlesque" => "Burlesque and Cabaret", "cabaret" => "Burlesque and Cabaret",
    "industrial/corporate" => "Corporate / Industrial"
  }.freeze

  class << self
    # In the order the editor lists them (the file's own): by how our
    # performers use them, not by the alphabet.
    def all_categories
      skills_config.keys.map(&:to_s)
    end

    def skills_for_category(category)
      skills_config[category.to_sym] || []
    end

    def all_skills
      skills_config.values.flatten.sort
    end

    def valid_skill?(category, skill_name)
      skills_for_category(category).include?(skill_name)
    end

    # [category, skill] for the listed skill of that name, however it was
    # typed; nil when it is not on the list.
    def find_listed(name)
      wanted = name.to_s.squish.downcase
      return nil if wanted.empty?

      all_categories.each do |category|
        found = skills_for_category(category).find { |skill| skill.downcase == wanted }
        return [ category, found ] if found
      end
      nil
    end

    def suggested_sections
      SUGGESTED_SECTIONS
    end

    # The suggestions a performer has no section for yet, given the names
    # of the sections they have.
    def sections_to_suggest(used_names)
      used = used_names.map { |name| name.to_s.squish.downcase }
      taken = used + used.filter_map { |name| SECTIONS_BEFORE[name]&.downcase }
      SUGGESTED_SECTIONS.reject { |name| taken.include?(name.downcase) }
    end

    def category_hint(category)
      CATEGORY_HINTS[category.to_s]
    end

    def category_display_name(category)
      return "Your own" if category.to_s == ProfileSkill::OWN

      CATEGORY_NAMES[category.to_s] || category.to_s.humanize
    end

    private

    def skills_config
      @skills_config ||= YAML.safe_load_file(
        Rails.root.join("config", "profile_skills.yml"),
        permitted_classes: [],
        permitted_symbols: [],
        aliases: true
      ).deep_symbolize_keys
    end
  end
end
