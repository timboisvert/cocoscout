# frozen_string_literal: true

require "rails_helper"

# The profile card (Profile refresh, piece 3): a person at a glance, opened
# from their name or headshot wherever they appear on an organization's pages.
RSpec.describe "The profile card", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Stars & Garters") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, name: "Friday Showcase") }
  let(:person) { create(:person, name: "Dana Morris", headline: "Comic and host", city: "Chicago", pronouns: "she/her") }

  def cast(role, at:, on: production, **show)
    create(:show_person_role_assignment, show: create(:show, production: on, date_and_time: at, **show), role: role, assignable: person)
  end

  def card = Nokogiri::HTML.fragment(response.body)

  before { org.people << person }

  describe ProfileCard do
    subject(:card) { described_class.new(person, organization: org) }

    let(:host) { create(:role, production: production, name: "Host") }
    let(:performer) { create(:role, production: production, name: "Performer") }

    it "counts the dates this organization cast them on, by role, and names the most recent and the next" do
      3.times { |n| cast(host, at: (n + 2).weeks.ago) }
      cast(performer, at: 3.days.ago.change(hour: 19))
      cast(host, at: 5.days.from_now)

      expect(card.roles).to eq([ [ "Host", 3 ], [ "Performer", 1 ] ])
      expect(card.roles_sentence).to eq("3 dates as Host and 1 as Performer")
      expect(card.most_recent_date.to_date).to eq(3.days.ago.to_date)
      expect(card.next_date.to_date).to eq(5.days.from_now.to_date)
    end

    it "leaves out rehearsals, meetings, canceled dates, and another organization's dates" do
      cast(host, at: 1.week.ago)
      cast(host, at: 2.weeks.ago, event_type: :rehearsal)
      cast(host, at: 3.weeks.ago, event_type: :meeting)
      cast(host, at: 4.weeks.ago, canceled: true)
      elsewhere = create(:production, organization: create(:organization))
      cast(create(:role, production: elsewhere, name: "Headliner"), at: 1.day.ago, on: elsewhere)

      expect(card.roles).to eq([ [ "Host", 1 ] ])
      expect(card.roles_sentence).to eq("1 date as Host")
      expect(card.most_recent_date.to_date).to eq(1.week.ago.to_date)
    end

    it "names three roles and counts the rest together" do
      { "Host" => 4, "Performer" => 3, "Judge" => 2, "Door" => 1, "Sound" => 1 }.each do |name, times|
        role = create(:role, production: production, name: name)
        times.times { |n| cast(role, at: (n + 1).weeks.ago) }
      end

      expect(card.roles_sentence).to eq("4 dates as Host, 3 as Performer, 2 as Judge, and 2 in other roles")
    end

    it "names the productions whose talent pool they are in, in this organization only" do
      production.talent_pool.people << person
      create(:production, organization: create(:organization), name: "Somewhere Else").talent_pool.people << person

      expect(card.pools_sentence).to eq("In the talent pool for Friday Showcase")
      expect(card.with_the_organization?).to be(true)
    end

    it "says nothing about an organization they have no history with" do
      expect(card.with_the_organization?).to be(false)
      expect(card.roles_sentence).to be_nil
      expect(card.pools_sentence).to be_nil
    end

    it "shows their credits and skills only while they show them on their profile" do
      person.performance_credits.create!(title: "Summer Roast Battle", role: "Performer", year_start: 2026, position: 0)
      person.performance_credits.create!(title: "Above the Bowling Alley", role: "Solo show", year_start: 2025, position: 1)
      person.profile_skills.create!(category: "comedy", skill_name: "Crowd work")

      expect(card.credits.map(&:title)).to eq([ "Summer Roast Battle", "Above the Bowling Alley" ])
      expect(card.skills).to eq([ "Crowd work" ])

      person.update!(performance_credits_visible: false, profile_skills_visible: false)
      hidden = described_class.new(person, organization: org)
      expect(hidden.credits).to be_empty
      expect(hidden.skills).to be_empty
    end

    it "takes the first video that plays in the page as the reel" do
      person.profile_videos.create!(title: "On the news", url: "https://www.facebook.com/watch/?v=1", position: 0)
      person.profile_videos.create!(title: "My reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", position: 1)

      expect(card.reel.title).to eq("My reel")
    end
  end

  describe "opened by someone on the team" do
    before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

    it "shows who they are, what they did with this organization, and what their profile says" do
      host = create(:role, production: production, name: "Host")
      2.times { |n| cast(host, at: (n + 1).weeks.ago) }
      production.talent_pool.people << person
      person.performance_credits.create!(title: "Summer Roast Battle", role: "Performer", year_start: 2026, position: 0)
      person.profile_skills.create!(category: "comedy", skill_name: "Crowd work")
      person.profile_videos.create!(title: "My reel", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")

      get card_manage_person_path(person)

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("<html")
      expect(card.at_css("[data-profile-card-person]")["data-profile-card-person"]).to eq(person.id.to_s)
      expect(card.text.squish).to include("Dana Morris", "Comic and host · Chicago", "she/her")
      with_us = card.at_css("[data-card-with-us]").text.squish
      expect(with_us).to include("With Stars & Garters", "2 dates as Host.", "Most recently #{I18n.l(1.week.ago.to_date, format: :long)}.", "In the talent pool for Friday Showcase.")
      expect(card.at_css("[data-card-credits]").text.squish).to include("Elsewhere", "Summer Roast Battle · Performer, 2026")
      expect(card.at_css("[data-card-skills]").text).to include("Crowd work")
      expect(card.at_css("[data-controller='profile-reel']")["data-profile-reel-name-value"]).to eq("My reel")
      expect(card.css("iframe")).to be_empty
      full = card.css("a").find { |a| a.text.squish == "Full profile" }
      expect(full["href"]).to eq(manage_contacts_person_path(person))
      expect(full["data-profile-card"]).to eq("false")
    end

    it "shows only a name for someone with nothing else, with no empty headings" do
      bare = create(:person, name: "Sam Blank")
      org.people << bare

      get card_manage_person_path(bare)

      expect(card.text.squish).to include("Sam Blank", "Full profile")
      expect(card.css("h4")).to be_empty
      expect(card.at_css("[data-card-skills]")).to be_nil
      expect(card.text).not_to include("Résumé")
    end

    it "is not there for a person outside the organization" do
      get card_manage_person_path(create(:person))

      expect(response).to have_http_status(:not_found)
    end

    it "puts the one sheet, and the listener that opens it, on the organization's pages" do
      get manage_contacts_path

      page = Nokogiri::HTML(response.body)
      listener = page.at_css("[data-controller='profile-card']")
      expect(listener["data-action"]).to eq("click@document->profile-card#open")
      expect(listener["data-profile-card-url-value"]).to eq("/manage/people/:id/card")
      expect(page.at_css("#profile-card-sheet [data-profile-card-target='body']")).to be_present
      expect(page.css("#profile-card-sheet").size).to eq(1)
    end
  end

  it "is not shown to someone who isn't signed in" do
    get card_manage_person_path(person)

    expect(response).not_to have_http_status(:ok)
    expect(response.body).not_to include("Dana Morris")
  end

  it "is not on a performer's own pages" do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get profile_path

    expect(response.body).not_to include("profile-card-sheet")
  end

  it "says their pronouns and their union under their name" do
    person.update!(union_status: "SAG-AFTRA")
    post handle_signin_path, params: { email_address: owner.email_address, password: password }

    get card_manage_person_path(person)

    expect(card.text.squish).to include("she/her · SAG-AFTRA")
  end
end
