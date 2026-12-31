# frozen_string_literal: true

require "rails_helper"

# An audition's People (1.5.3, Tim 2026-12-19): one list by stage, and a
# person's card in the right column with what a producer sees of them where
# they are deciding (Profile refresh, piece 8: their picture and what is
# under their name, the reel, their newest credits, what the organization
# knows of them), their answers, and the one vote. A person's page in
# Contacts has every credit, their training, and their skills.
RSpec.describe "An audition's People", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Stars & Garters") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, name: "Spring Showcase") }
  let(:cycle) { create(:audition_cycle, production: production, active: true) }
  let(:person) do
    create(:person, name: "Dana Morris", public_key: "danamorris", headline: "Comic and host", city: "Chicago", pronouns: "she/her",
                    union_status: "Non-union", representation: "Lakeshore Talent", bio: "Hosts the Friday showcase.")
  end
  let!(:request_for_dana) { create(:audition_request, audition_cycle: cycle, requestable: person, created_at: 2.days.ago) }

  before do
    org.people << person
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  def page = Nokogiri::HTML(response.body)

  def panel = page.at_css("[data-card-profile] [data-profile-panel]")

  def open_request(request = request_for_dana)
    get manage_audition_path(cycle, person: request.requestable_id)
    expect(response).to have_http_status(:ok)
  end

  def fill!
    person.profile_videos.create!(title: "Stand-up reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")
    person.profile_videos.create!(title: "Hosting", url: "https://vimeo.com/123456789")
    person.profile_videos.create!(title: "Crowd work", url: "https://vimeo.com/223456789")
    person.performance_credits.create!(title: "Open mic at Lou's", role: "Comic", year_start: 2021, position: 0)
    person.performance_credits.create!(title: "The Friday Showcase", role: "Host", location: "Stars & Garters", year_start: 2026, position: 1,
                                       production: create(:production, organization: org, name: "The Friday Showcase"))
    person.performance_credits.create!(title: "Summer Roast Battle", role: "Performer", location: "Second Balcony Comedy", year_start: 2025, position: 2)
    person.performance_credits.create!(title: "Late Lineup", role: "Featured comic", year_start: 2024, position: 3)
    person.performance_credits.create!(title: "Very first show", role: "Comic", year_start: 2019, position: 4)
    person.training_credits.create!(institution: "Lakeshore Improv School", program: "Conservatory", year_start: 2022, year_end: 2024)
    person.profile_skills.create!(category: "comedy_styles", skill_name: "Crowd Work")
  end

  it "puts their profile on the left: what is under their name, the reel with its other clips put away, and their newest credits" do
    fill!

    open_request

    expect(panel.at_css("[data-panel-headline]").text).to eq("Comic and host · Chicago")
    expect(panel.text.squish).to include("she/her · Non-union · Represented by Lakeshore Talent", "Hosts the Friday showcase.")
    reel = panel.at_css("[data-controller='profile-reel']")
    expect(reel["data-clips"]).to eq("line")
    expect(reel.at_css("[data-profile-reel-target='more']").text).to eq("2 more clips")
    expect(reel.at_css("[data-profile-reel-target='clips']")["class"].split).to include("hidden")
    expect(panel.css("iframe")).to be_empty
    rows = panel.css("[data-panel-credits] p").map { |row| row.text.squish }
    expect(rows).to eq([ "2026 The Friday Showcase · Host · with you", "2025 Summer Roast Battle · Performer · Second Balcony Comedy",
                         "2024 Late Lineup · Featured comic", "2021 Open mic at Lou's · Comic" ])
    all = panel.at_css("[data-panel-all]")
    expect(all.text).to eq("All 7 credits, training, and skills")
    expect(all["href"]).to eq(manage_contacts_person_path(person, anchor: "profile"))
  end

  it "offers their full profile, their résumé, and a message, with everyone in the list beside the card" do
    fill!
    create(:audition_request, audition_cycle: cycle, created_at: 3.days.ago, requestable: create(:person, name: "Early Ed"))

    open_request

    buttons = panel.css("a, button").to_h { |one| [ one.text.squish, one["href"] ] }
    expect(buttons).to include("Full profile" => manage_contacts_person_path(person), "Résumé" => public_profile_resume_path("danamorris"))
    expect(buttons).to have_key("Message")
    expect(panel.at_css("[data-controller='compose-message']")["data-compose-message-recipient-id-value"]).to eq(person.id.to_s)
    expect(page.css("[data-person-row]").map { |row| row.text.squish }.join(" ")).to include("Early Ed", "Dana Morris")
    expect(page.at_css("[data-person-row='#{person.id}']")["class"]).to include("bg-pink-50")
  end

  it "gives the résumé they uploaded before the one their profile makes, and none when there is neither" do
    open_request
    expect(panel.css("a").map { |link| link.text.squish }).not_to include("Résumé")
    expect(panel.at_css("[data-panel-all]")).to be_nil

    person.profile_resumes.new(name: "Theatrical", is_primary: true).tap do |resume|
      resume.file.attach(io: StringIO.new("%PDF-1.4"), filename: "theatrical.pdf", content_type: "application/pdf")
      resume.save!
    end
    open_request
    expect(panel.css("a").find { |link| link.text.squish == "Résumé" }["href"]).to include("/rails/active_storage/")
  end

  it "says on the right what the organization knows of them, in the same cards as their answers" do
    host = create(:role, production: production, name: "Host")
    [ 40, 10 ].each do |days|
      show = create(:show, production: production, date_and_time: days.days.ago)
      ShowPersonRoleAssignment.create!(show: show, role: host, assignable: person)
    end

    open_request

    card = page.at_css("[data-with-organization]")
    expect(card.at_css("h3").text).to eq("With Stars & Garters")
    expect(card.text.squish).to include("2 dates as Host since", "Last on stage")
  end

  it "says so when they have never been on stage with the organization" do
    open_request

    expect(page.at_css("[data-with-organization]").text.squish).to include("No dates on stage with Stars & Garters yet.")
  end

  it "sends the way on to their public profile for someone who is no longer in Contacts, and offers no history" do
    fill!
    org.people.delete(person)

    open_request

    full = panel.css("a").find { |link| link.text.squish == "Full profile" }
    expect([ full["href"], full["target"] ]).to eq([ public_profile_path("danamorris"), "_blank" ])
    expect(panel.at_css("[data-panel-all]")["href"]).to eq(public_profile_path("danamorris"))
    expect(page.at_css("[data-controller='history-modal']")).to be_nil

    person.update!(public_profile_enabled: false)
    open_request
    expect(panel.css("a").map { |link| link.text.squish }).not_to include("Full profile")
  end

  # One person from before addresses had to be three characters long has a
  # two-character one, which the public profile's route refuses: the page
  # raised for their audition request.
  it "opens for someone whose address the public profile cannot serve, with no link to it" do
    fill!
    person.update_columns(public_key: "em")
    org.people.delete(person)

    open_request

    expect(person.public_page_key).to be_nil
    expect(panel.css("a").map { |link| link.text.squish }).not_to include("Full profile", "Résumé")
    expect(panel.at_css("[data-panel-all]")).to be_nil
  end

  it "shows nothing they keep off their profile" do
    fill!
    person.update!(performance_credits_visible: false, bio_visible: false)

    open_request

    expect(panel.at_css("[data-panel-credits]")).to be_nil
    expect(panel.at_css("[data-panel-bio]")).to be_nil
    expect(panel.at_css("[data-panel-all]").text).to eq("All 2 credits, training, and skills")
  end

  # One vote per reviewer per person (Tim, 2026-12-19: "Merge them"), with
  # a note for the team and the way on to the next person to vote on.
  describe "Your vote" do
    before { cycle.update!(voting_enabled: true) }

    def vote_box = page.at_css("[data-card-vote]")

    it "offers Yes, Maybe, and No, a note, and the next person still to vote on" do
      later = create(:audition_request, audition_cycle: cycle, created_at: 1.day.ago, requestable: create(:person, name: "Late Lou"))

      open_request

      expect(vote_box.css("button[name='vote']").map { |b| [ b.text.squish, b["value"], b["aria-pressed"] ] }).to eq(
        [ [ "Yes", "yes", "false" ], [ "Maybe", "maybe", "false" ], [ "No", "no", "false" ] ]
      )
      expect(vote_box.text.squish).to include("Nobody has voted yet.", "1 left to vote on.", "Next: Late Lou")
      expect(vote_box.at_css("a[href='#{manage_audition_path(cycle, person: later.requestable_id)}']")).to be_present
    end

    it "saves a vote with its note, changes it, and takes it back when pressed again" do
      post manage_audition_person_vote_path(cycle, person), params: { vote: "maybe", comment: "Strong read." }
      vote = AuditionRequestVote.find_by!(audition_request: request_for_dana, user: owner)
      expect([ vote.vote, vote.comment ]).to eq([ "maybe", "Strong read." ])

      open_request
      expect(vote_box.css("button[aria-pressed='true']").map { |b| b.text.squish }).to eq([ "Maybe" ])
      expect(vote_box.at_css("input[name='comment']")["value"]).to eq("Strong read.")
      expect(vote_box.text.squish).to include("The team: 1 maybe.", "Strong read.")

      post manage_audition_person_vote_path(cycle, person), params: { vote: "yes", comment: "Strong read." }
      expect(vote.reload.vote).to eq("yes")
      post manage_audition_person_vote_path(cycle, person), params: { vote: "yes", comment: "Strong read." }
      expect(AuditionRequestVote.exists?(vote.id)).to be(false)
    end

    it "saves a first vote of yes that has no note" do
      post manage_audition_person_vote_path(cycle, person), params: { vote: "yes", comment: "" }

      expect(AuditionRequestVote.find_by(audition_request: request_for_dana, user: owner)&.vote).to eq("yes")
    end

    it "can't be changed once the person's decision has been sent" do
      post manage_audition_person_vote_path(cycle, person), params: { vote: "maybe", comment: "Strong read." }
      AuditionDecision.create!(audition_cycle: cycle, person: person, outcome: "not_this_time", notified_at: Time.current)

      post manage_audition_person_vote_path(cycle, person), params: { vote: "no", comment: "Changed my mind." }
      vote = AuditionRequestVote.find_by!(audition_request: request_for_dana, user: owner)
      expect([ vote.vote, vote.comment ]).to eq([ "maybe", "Strong read." ])

      open_request
      expect(vote_box.css("button[name='vote']")).to be_empty
      expect(vote_box.text.squish).to include("You voted maybe.", "decision has been sent, so votes on them can't be changed.", "Strong read.")
    end

    it "is not there when voting is not enabled" do
      cycle.update!(voting_enabled: false)

      open_request

      expect(vote_box).to be_nil
    end
  end

  describe "their page in Contacts" do
    it "has every credit by section, their training, and their skills" do
      fill!
      section = person.performance_sections.create!(name: "Stand-up", position: 0)
      person.performance_credits.find_by!(title: "Late Lineup").update!(performance_section: section)

      get manage_contacts_person_path(person)

      parts = page.at_css("#profile[data-profile-parts]")
      expect(parts.css("[data-parts-credits] h3").map(&:text)).to eq([ "Stand-up", "Other credits" ])
      expect(parts.css("[data-parts-credits] p").size).to eq(5)
      expect(parts.at_css("[data-parts-credits]").text.squish).to include("The Friday Showcase · Host · with you")
      expect(parts.at_css("[data-parts-training]").text.squish).to include("2022 to 2024 Conservatory · Lakeshore Improv School")
      expect(parts.css("[data-parts-skills] li").map(&:text)).to eq([ "Crowd Work" ])
    end

    it "leaves out what they keep off their profile, and the whole box when there is nothing" do
      get manage_contacts_person_path(person)
      expect(page.at_css("[data-profile-parts]")).to be_nil

      fill!
      person.update!(performance_credits_visible: false, training_credits_visible: false)
      get manage_contacts_person_path(person)
      parts = page.at_css("[data-profile-parts]")
      expect(parts.at_css("[data-parts-credits]")).to be_nil
      expect(parts.at_css("[data-parts-training]")).to be_nil
      expect(parts.at_css("[data-parts-skills]")).to be_present
    end
  end
end
