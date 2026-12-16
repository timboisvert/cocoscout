# frozen_string_literal: true

require "rails_helper"

RSpec.describe ProfileSkillsService do
  describe ".all_categories" do
    it "returns an array of category names" do
      categories = described_class.all_categories
      expect(categories).to be_an(Array)
      expect(categories).to all(be_a(String))
    end

    it "returns them in the order the editor lists them, not by the alphabet" do
      categories = described_class.all_categories
      expect(categories.first(3)).to eq(%w[comedy_styles acting_on_camera accents_dialects])
      expect(categories).not_to eq(categories.sort)
    end
  end

  describe ".skills_for_category" do
    it "returns skills for a valid category" do
      categories = described_class.all_categories
      skip "No categories configured" if categories.empty?

      skills = described_class.skills_for_category(categories.first)
      expect(skills).to be_an(Array)
    end

    it "returns empty array for invalid category" do
      skills = described_class.skills_for_category("nonexistent_category")
      expect(skills).to eq([])
    end
  end

  describe ".all_skills" do
    it "returns a sorted array of all skills" do
      skills = described_class.all_skills
      expect(skills).to be_an(Array)
      expect(skills).to eq(skills.sort)
    end
  end

  describe ".valid_skill?" do
    it "returns true for valid skill in category" do
      categories = described_class.all_categories
      skip "No categories configured" if categories.empty?

      category = categories.first
      skills = described_class.skills_for_category(category)
      skip "No skills in category" if skills.empty?

      expect(described_class.valid_skill?(category, skills.first)).to be true
    end

    it "returns false for invalid skill" do
      categories = described_class.all_categories
      skip "No categories configured" if categories.empty?

      expect(described_class.valid_skill?(categories.first, "fake_skill_xyz")).to be false
    end
  end

  describe ".suggested_sections" do
    it "returns an array of section names" do
      sections = described_class.suggested_sections
      expect(sections).to be_an(Array)
      expect(sections).to include("Theater", "Film", "Television")
    end
  end

  describe ".category_display_name" do
    it "names a category in plain words" do
      expect(described_class.category_display_name("dance_styles")).to eq("Dance")
      expect(described_class.category_display_name("accents_dialects")).to eq("Accents and dialects")
      expect(described_class.category_display_name("languages")).to eq("Languages")
      expect(described_class.category_display_name(ProfileSkill::OWN)).to eq("Your own")
    end

    it "has words for every category on the list" do
      names = described_class.all_categories.map { |category| described_class.category_display_name(category) }
      expect(names).to all(match(/\A[A-Z][a-z]+(,? and|,? [a-z-]+)*\z/))
      expect(names.uniq.size).to eq(16)
    end
  end

  describe ".find_listed" do
    it "finds a listed skill however it was typed" do
      expect(described_class.find_listed("  spanish ")).to eq(%w[languages Spanish])
      # A name that is both a language and an accent is the accent, as it was: accents come first.
      expect(described_class.find_listed("french")).to eq(%w[accents_dialects French])
      expect(described_class.find_listed("Auctioneering")).to be_nil
      expect(described_class.find_listed("")).to be_nil
    end
  end
end
