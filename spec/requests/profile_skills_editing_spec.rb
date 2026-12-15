# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261214233000_profile_skills_keep_their_order")

# Skills in the profile editor (Profile refresh, piece 5): the performer's
# own in their own order, the whole list found by typing, and a skill of
# their own that is not on it.
RSpec.describe "Editing skills on a profile", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris", public_key: "danamorris") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" } }

  def page = Nokogiri::HTML(response.body)

  def save(skills) = patch(update_profile_path(person), as: :turbo_stream, params: { person: { profile_skills_attributes: skills } })

  def redrawn = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream[target='skills'] template")

  def notice = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream[target='notice-container'] template").text.squish

  def names = person.profile_skills.reload.map(&:skill_name)

  it "adds a listed skill after the ones already there, and takes one off" do
    save("1" => { category: "languages", skill_name: "Spanish" })
    save("2" => { category: "comedy_styles", skill_name: "Satire" })
    save("3" => { category: "languages", skill_name: "French" })
    expect(names).to eq(%w[Spanish Satire French])
    expect(person.profile_skills.map(&:position)).to eq([ 0, 1, 2 ])

    satire = person.profile_skills.find_by(skill_name: "Satire")
    save("0" => { id: satire.id, _destroy: "1" })
    expect(names).to eq(%w[Spanish French])
  end

  it "draws their skills as chips in their order, and the list with theirs pressed" do
    person.profile_skills.create!(category: "languages", skill_name: "Spanish", position: 1)
    juggling = person.profile_skills.create!(category: "your_own", skill_name: "Auctioneering", position: 0)
    get profile_section_path("skills")

    section = page.at_css("#skills")
    expect(section.at_css("[data-your-skills] h3").text).to eq("Your skills (2)")
    chips = section.css("[data-skill-chip]")
    expect(chips.map { |chip| chip["data-skill-name"] }).to eq(%w[Auctioneering Spanish])
    expect(chips.first["data-skill-id"]).to eq(juggling.id.to_s)
    expect(chips.first["data-action"]).to include("keydown.left->profile-skills#earlier:prevent", "keydown.right->profile-skills#later:prevent", "click->profile-skills#chipPressed")
    expect(chips.first.at_css("input.destroy-field")["value"]).to eq("0")
    # The X is for a mouse; touched, the chip itself opens the one menu.
    expect(chips.first.at_css("button[aria-label='Remove Auctioneering']").parent["class"]).to include("hidden", "sm:pointer-fine:inline-flex")
    expect(section.at_css("#skill-actions").css("[role='menuitem']").map { |item| [ item.text.squish, item["data-act"] ] })
      .to eq([ [ "Move to the front", "front" ], [ "Move earlier", "earlier" ], [ "Move later", "later" ], [ "Remove", "remove" ] ])

    spanish = section.at_css("[data-listed-skill][data-name='Spanish']")
    expect([ spanish["aria-pressed"], spanish["data-category"], spanish["data-skill-id"] ]).to eq([ "true", "languages", person.profile_skills.find_by(skill_name: "Spanish").id.to_s ])
    french = section.at_css("[data-listed-skill][data-name='French']")
    expect([ french["aria-pressed"], french["data-skill-id"] ]).to eq([ "false", "" ])
    expect(section.css("[data-profile-skills-target='categoryButton']").find { |button| button["data-category"] == "languages" }.text.squish).to eq("Languages 1")
    expect(section.at_css("#skill-search")).to be_present
    expect(section.at_css("#skill-own")["name"]).to be_nil
  end

  it "saves a new order" do
    spanish = person.profile_skills.create!(category: "languages", skill_name: "Spanish", position: 0)
    satire = person.profile_skills.create!(category: "comedy_styles", skill_name: "Satire", position: 1)

    save("0" => { id: spanish.id, position: 1 }, "1" => { id: satire.id, position: 0 })

    expect(names).to eq(%w[Satire Spanish])
    expect(redrawn.css("[data-skill-chip]").map { |chip| chip["data-skill-name"] }).to eq(%w[Satire Spanish])
  end

  it "adds a skill of their own, and files one that is on the list under the list's name" do
    save("1" => { category: "your_own", skill_name: "  Auctioneering " })
    save("2" => { category: "your_own", skill_name: "spanish" })

    expect(person.profile_skills.reload.map { |skill| [ skill.category, skill.skill_name ] }).to eq([ %w[your_own Auctioneering], %w[languages Spanish] ])
  end

  it "says so when a skill typed in is already theirs" do
    person.profile_skills.create!(category: "languages", skill_name: "Spanish")

    save("1" => { category: "your_own", skill_name: "Spanish" })

    expect(person.profile_skills.count).to eq(1)
    expect(notice).to eq("That skill is already one of your skills")
  end

  it "shows skills on the page and the profile card in their order" do
    person.profile_skills.create!(category: "languages", skill_name: "Spanish", position: 1)
    person.profile_skills.create!(category: "your_own", skill_name: "Auctioneering", position: 0)

    get "/danamorris"

    expect(page.css("section#training li").map { |skill| skill.text.squish }).to eq(%w[Auctioneering Spanish])
    expect(ProfileCard.new(person, organization: create(:organization)).skills).to eq(%w[Auctioneering Spanish])
  end

  it "lists the categories in their own order, comedy first, with a line under the accents" do
    get profile_section_path("skills")

    section = page.at_css("#skills")
    buttons = section.css("[data-profile-skills-target='categoryButton']")
    expect(buttons.map { |button| button.text.squish }.first(4)).to eq([ "Comedy, improv, and hosting", "Acting and on-camera", "Accents and dialects", "Singing" ])
    expect(buttons.size).to eq(16)
    expect(buttons.last.text.squish).to eq("Practical skills")
    panels = section.css("[data-profile-skills-target='categoryPanel']")
    expect(panels.map { |panel| panel["data-category"] }).to eq(ProfileSkillsService.all_categories)
    hints = panels.to_h { |panel| [ panel["data-category"], panel.at_css("[data-category-hint]")&.text&.squish ] }.compact
    expect(hints).to eq("accents_dialects" => "Choose only the accents you can keep up through a whole scene.")
    expect(section.at_css("[data-listed-skill][data-name='Teleprompter']")["data-category"]).to eq("acting_on_camera")
  end

  it "starts every skill in the place it already had" do
    ProfileSkill.insert_all([
      { profileable_type: "Person", profileable_id: person.id, category: "languages", skill_name: "Spanish", position: 0, created_at: Time.current, updated_at: Time.current },
      { profileable_type: "Person", profileable_id: person.id, category: "comedy_styles", skill_name: "Satire", position: 0, created_at: Time.current, updated_at: Time.current },
      { profileable_type: "Person", profileable_id: person.id, category: "languages", skill_name: "French", position: 0, created_at: Time.current, updated_at: Time.current }
    ])
    migration = ProfileSkillsKeepTheirOrder.new
    allow(migration).to receive(:add_column)

    migration.up

    # By category, then by name: the order every page and card listed them in.
    expect(names).to eq(%w[Satire French Spanish])
    expect(person.profile_skills.map(&:position)).to eq([ 0, 1, 2 ])
  end
end
