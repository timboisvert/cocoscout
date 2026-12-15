# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261214235500_profile_skills_take_the_reviewed_list")

# The skills list after its review (Tim ran it past another tool and
# brought back its review, 2026-12-14): sixteen categories in the order our
# performers use them, and a migration that refiles what performers had
# already chosen so that nothing anyone chose leaves their profile.
RSpec.describe "The reviewed skills list" do
  let(:migration) { ProfileSkillsTakeTheReviewedList.new.tap { |m| allow(m).to receive(:say) } }
  let(:before_the_review) do
    YAML.safe_load_file(Rails.root.join("spec/fixtures/files/profile_skills_before_the_review.yml")).flat_map { |category, skills| skills.map { |skill| [ category, skill ] } }
  end
  let(:listed) { ProfileSkillsService.all_categories.flat_map { |category| ProfileSkillsService.skills_for_category(category).map { |skill| [ category, skill ] } } }
  let(:person) { create(:person) }

  def add(category, name, position)
    ProfileSkill.insert_all([ { profileable_type: "Person", profileable_id: person.id, category: category, skill_name: name, position: position, created_at: Time.current, updated_at: Time.current } ])
  end

  def filed = person.profile_skills.reload.map { |skill| [ skill.category, skill.skill_name, skill.position ] }

  describe "the list" do
    it "has its sixteen categories in the order the editor lists them, comedy first" do
      expect(ProfileSkillsService.all_categories.map { |category| ProfileSkillsService.category_display_name(category) }).to eq([
        "Comedy, improv, and hosting", "Acting and on-camera", "Accents and dialects", "Singing", "Vocal range", "Voice work", "Dance",
        "Musical instruments and music", "Physical theater and puppetry", "Circus and aerial", "Combat, stunts, and martial arts", "Languages",
        "Magic and variety", "Writing and creation", "Sports, outdoors, and driving", "Practical skills"
      ])
      expect(ProfileSkillsService.category_display_name(ProfileSkill::OWN)).to eq("Your own")
    end

    it "has every skill once, short enough to save, in American spelling" do
      names = listed.map(&:last)
      expect(names.size).to eq(333)
      # A skill is shown by its name alone, so a name is there once. The one
      # exception is older than the review: a language and the accent of the same name.
      expect(names.tally.select { |_, times| times > 1 }.keys).to match_array(%w[French German Italian Polish Russian])
      expect(names.map(&:size).max).to be <= 50
      expect(names.grep(/Theatre/)).to be_empty
      expect(names).to include("Clean Stand-Up", "Hosting / Emceeing", "Crowd Work", "General American", "Teleprompter", "Sketch Writing", "Jazz", "Jazz (Singing)")
      # The review's own first cuts, and the skills it took off.
      expect(names).not_to include("Cold Reading", "Dialect Work", "English", "Driving (Automatic)", "Street Magic", "Pilates")
    end

    it "says, under the accents, to choose only the ones they can keep up" do
      expect(ProfileSkillsService.category_hint("accents_dialects")).to eq("Choose only the accents you can keep up through a whole scene.")
      expect(ProfileSkillsService.category_hint("languages")).to be_nil
    end
  end

  describe "what performers had already chosen" do
    it "gives every skill on the old list a place: where it was, a new place on the list, or the performer's own" do
      expect(before_the_review.size).to eq(193)
      moves = ProfileSkillsTakeTheReviewedList::MOVES
      own = ProfileSkillsTakeTheReviewedList::OWN
      before_the_review.each do |pair|
        homes = [ listed.include?(pair), moves.key?(pair), own.include?(pair) ]
        expect(homes.count(true)).to eq(1), "#{pair.inspect} is #{homes.inspect} (still listed, moved, the performer's own)"
      end
      # Nothing is sent somewhere that is not on the list, and nothing is refiled that was not on the old one.
      expect(moves.values - listed).to be_empty
      expect((moves.keys + own) - before_the_review).to be_empty
    end

    it "moves a skill to its new place and name, and leaves its place in the performer's order alone" do
      add("accents_dialects", "Texas", 0)
      add("comedy_styles", "Satire", 1)
      add("voice_types", "Singing (Musical Theatre)", 2)
      add("special_skills", "Driving (Manual)", 3)
      add("voice_types", "Tenor", 4)

      migration.up

      expect(filed).to eq([ [ "accents_dialects", "Texan", 0 ], [ "comedy_styles", "Satire", 1 ], [ "singing", "Musical Theater", 2 ],
                            [ "sports_outdoors", "Manual Transmission", 3 ], [ "voice_types", "Tenor", 4 ] ])
    end

    it "keeps a skill that left the list as the performer's own, in the same words" do
      add("languages", "English", 0)
      add("voice_types", "Voice-Over", 1)
      add("special_skills", "Horseback Riding", 2)

      migration.up

      expect(filed).to eq([ [ "your_own", "English", 0 ], [ "your_own", "Voice-Over", 1 ], [ "your_own", "Horseback Riding", 2 ] ])
      # They can still be saved: a skill of their own is only ever refiled when the list has it.
      expect(person.profile_skills.reload).to all(be_valid)
    end

    it "keeps the earlier one where a profile would have the same skill twice" do
      add("technical_skills", "Storytelling", 0) # goes to comedy, where they already have it, later
      add("languages", "Spanish", 1)
      add("comedy_styles", "Storytelling", 2)
      add("voice_types", "Singing (Pop)", 5)     # the two are one skill now
      add("voice_types", "Singing (Rock)", 3)
      add("circus_physical", "Aerial Silks", 6)  # already where the dance one is going, earlier
      add("dance_styles", "Aerial Silks", 7)

      migration.up

      expect(filed).to eq([ [ "comedy_styles", "Storytelling", 0 ], [ "languages", "Spanish", 1 ], [ "singing", "Pop / Rock", 3 ], [ "circus_physical", "Aerial Silks", 6 ] ])
    end

    it "changes nothing the second time, and nothing that was not on the old list" do
      add("accents_dialects", "Texas", 0)
      add("languages", "English", 1)
      add("your_own", "Auctioneering", 2)
      add("somewhere_else", "Something Else", 3)
      migration.up
      first = filed

      migration.up

      expect(filed).to eq(first)
      expect(first).to eq([ [ "accents_dialects", "Texan", 0 ], [ "your_own", "English", 1 ], [ "your_own", "Auctioneering", 2 ], [ "somewhere_else", "Something Else", 3 ] ])
    end

    it "shows the same words on the public profile and the profile card afterwards" do
      add("languages", "English", 0)
      add("comedy_styles", "Clowning", 1)
      add("voice_types", "Narration", 2)
      person.update!(public_key: "danamorris", public_profile_enabled: true)

      migration.up

      expect(ProfileCard.new(person, organization: create(:organization)).skills).to eq(%w[English Clowning Narration])
    end
  end

  describe "the names suggested for a performer's credit sections" do
    it "are the reviewed ones, with the work most of our performers do first" do
      expect(ProfileSkillsService.suggested_sections.first(8)).to eq([ "Stand-Up Comedy", "Improv", "Sketch Comedy", "Live Events / Hosting", "Theater", "Musical Theater", "Film", "Television" ])
      expect(ProfileSkillsService.suggested_sections).to match_array([
        "Theater", "Musical Theater", "Film", "Television", "Digital / Web Series", "Commercials", "Print / Modeling", "Voiceover and Audio", "Animation",
        "Video Games", "Podcast", "Stand-Up Comedy", "Improv", "Sketch Comedy", "Live Events / Hosting", "Dance", "Opera", "Live Music / Concerts",
        "Circus and Variety", "Magic", "Drag", "Burlesque and Cabaret", "Corporate / Industrial", "Motion Capture"
      ])
    end

    it "never offers a section the performer has, under its name or the name it was suggested by before" do
      offered = ProfileSkillsService.sections_to_suggest([ "Theatre", " improv ", "Web Series", "Cabaret", "My solo shows" ])

      expect(offered).not_to include("Theater", "Improv", "Digital / Web Series", "Burlesque and Cabaret")
      expect(offered).to include("Stand-Up Comedy", "Musical Theater", "Film")
    end
  end
end
