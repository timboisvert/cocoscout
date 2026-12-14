# frozen_string_literal: true

class ProfileSkillsService
  # "accents_dialects" is "Accents and dialects"; the rest read as they are
  # ("dance_styles" is "Dance styles").
  CATEGORY_NAMES = {
    "accents_dialects" => "Accents and dialects", "magic_illusion" => "Magic and illusion",
    "circus_physical" => "Circus and physical", "combat_movement" => "Combat and movement"
  }.freeze

  class << self
    def all_categories
      skills_config.keys.map(&:to_s).sort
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
      [
        "Theatre",
        "Musical Theatre",
        "Film",
        "Television",
        "Web Series",
        "Commercials",
        "Voice-Over",
        "Stand-Up Comedy",
        "Improv",
        "Sketch Comedy",
        "Dance",
        "Music/Concerts",
        "Magic",
        "Circus Arts",
        "Burlesque",
        "Cabaret",
        "Industrial/Corporate",
        "Motion Capture",
        "New Media"
      ]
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
