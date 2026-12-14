# frozen_string_literal: true

require "rails_helper"

# The profile editor as "Your page" (Profile refresh, piece 4): a header that
# says where the page lives, the list of what is left, what the page shows,
# and the sections in the order the page shows them.
RSpec.describe "The profile editor, as your page", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris", public_key: "danamorris") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" } }

  def page = Nokogiri::HTML(response.body)

  def steps = page.css("#profile-checklist [data-step]").to_h { |step| [ step["data-step"], step["data-done"] == "true" ] }

  describe "the header" do
    it "says whose page it is and where it lives, with the ways out to it" do
      get profile_path

      header = page.at_css("#public-profile")
      expect(header.at_css("h1").text).to eq("Your page")
      live = header.css("[data-profile-visibility-target='content']").first
      expect(live.text.squish).to include("Dana Morris, live at", "/danamorris", "Changes save as you make them.")
      expect(live["class"]).not_to include("hidden")
      expect(header.at_css("[data-profile-visibility-target='off']")["class"]).to include("hidden")
      expect(header.at_css("[data-copy-url-target='button']")["data-url"]).to eq(public_profile_url("danamorris"))
      visitor = header.css("a").find { |a| a.text.squish == "View as a visitor" }
      expect(visitor["href"]).to eq(public_profile_url("danamorris"))
      expect(visitor["target"]).to eq("_blank")
      expect(header.css("button").map { |button| button.text.squish }).to include("Copy link", "Share", "Change address")
      expect(header.at_css("input[type='checkbox'][name='person[public_profile_enabled]']")).to be_present
    end

    it "says the page is off and hides the ways to share it, and leaves every section open, while it is off" do
      person.update!(public_profile_enabled: false)

      get profile_path

      header = page.at_css("#public-profile")
      off = header.at_css("[data-profile-visibility-target='off']")
      expect(off.text.squish).to include("Your page is turned off, so nobody can open it. The organizations you work with still see your profile.")
      expect(off["class"]).not_to include("hidden")
      header.css("[data-profile-visibility-target='content']").each { |piece| expect(piece["class"]).to include("hidden") }
      # Organizations see the profile either way, so it can still be changed.
      expect(page.css("[data-profile-visibility-target='sections'], [data-profile-visibility-target='menuItems']")).to be_empty
      %w[basic-info headshots resumes profile-checklist].each { |id| expect(page.at_css("##{id}").ancestors.map { |node| node["class"].to_s.split }.flatten).not_to include("hidden") }
      expect(page.css("a[href='#headshots']").size).to be >= 2
    end
  end

  describe "the list of what is left" do
    it "starts with nothing done, and each step leads to its part of the editor" do
      get profile_path

      expect(page.at_css("#profile-checklist h2").text).to eq("0 of 7 done")
      expect(steps.keys).to eq(%w[headshot headline video bio credit skills resume])
      expect(steps.values).to all(be(false))
      links = page.css("#profile-checklist a").to_h { |a| [ a["aria-label"], a["href"] ] }
      expect(links).to eq("Add a headshot" => "#headshots", "Add one line about what you do" => "#basic-info", "Add a reel or a clip" => "#videos",
                          "Add a few words about you" => "#bio", "Add a credit" => "#performance-history", "Add your skills" => "#skills", "Add a résumé" => "#resumes")
      links.each_value { |anchor| expect(page.at_css(anchor)).to be_present }
    end

    it "counts what the profile already has" do
      person.update!(headline: "Comic and host", bio: "Dana hosts the Friday showcase.")
      person.profile_videos.create!(url: "https://vimeo.com/123456789")
      person.performance_credits.create!(title: "Summer Roast Battle", year_start: 2026, position: 0)
      person.profile_skills.create!(category: "comedy", skill_name: "Crowd work")
      create(:profile_headshot, :primary, :with_image, profileable: person)

      get profile_path

      expect(page.at_css("#profile-checklist h2").text).to eq("6 of 7 done")
      expect(steps).to eq("headshot" => true, "headline" => true, "video" => true, "bio" => true, "credit" => true, "skills" => true, "resume" => false)
      expect(page.at_css("#profile-checklist [data-step='headline']").text.squish).to eq("One line about what you do, done")
      expect(page.css("#profile-checklist a").size).to eq(1)
    end

    it "is redrawn by a save, and an empty bio does not count" do
      person.update!(bio: "<div> </div>")
      expect(ProfileChecklist.new(person).steps.find { |step| step.key == :bio }.done).to be(false)

      patch update_profile_path(person), params: { person: { headline: "Comic and host" } }, as: :turbo_stream

      expect(response.media_type).to eq("text/vnd.turbo-stream.html")
      stream = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream[target='profile-checklist']")
      expect(stream["action"]).to eq("replace")
      expect(stream.at_css("template").inner_html).to include("1 of 7 done")
    end

    it "says so when the list is done" do
      list = ProfileChecklist.new(person)
      allow(ProfileChecklist).to receive(:new).and_return(list)
      allow(list).to receive(:steps).and_return(list.steps.map { |step| step.dup.tap { |done| done.done = true } })

      get profile_path

      expect(page.at_css("#profile-checklist").text.squish).to include("7 of 7 done", "Your page has everything on this list.")
      expect(page.css("#profile-checklist a")).to be_empty
    end
  end

  it "says what the page shows, in words that are true whatever is switched on" do
    get profile_path

    words = page.at_css("#profile-shows").text.squish
    expect(words).to include("Your email and phone are on your page only while Show Contact Information is turned on.")
    expect(words).to include("Your pay, tax forms, and availability are never on your page.")
  end

  it "lists the sections in the order the page shows them, in the page, the side list, and the phone's list" do
    get profile_path

    order = %w[basic-info headshots social-media videos bio performance-history training skills resumes groups]
    expect(page.css("main [id]").map { |node| node["id"] } & order).to eq(order)
    side = page.css("a[href^='#']").map { |a| a["href"].delete_prefix("#") }
    expect(side.each_cons(order.size).to_a).to include(order)
    expect(side.count("basic-info")).to be >= 2
  end

  describe "the union" do
    it "is saved from the editor in the performer's own words, and offered as they type" do
      get profile_path
      field = page.at_css("input[name='person[union_status]']")
      expect(field["list"]).to eq("union-suggestions")
      expect(page.css("#union-suggestions option").map { |option| option["value"] }).to include("Non-union", "SAG-AFTRA")

      patch update_profile_path(person), params: { person: { union_status: "Non-union" } }, as: :turbo_stream

      expect(person.reload.union_status).to eq("Non-union")
    end

    it "is under their name on their page, beside their pronouns, and left out when blank" do
      person.update!(pronouns: "she/her", union_status: "SAG-AFTRA")
      get public_profile_path("danamorris")
      expect(page.css("[data-tags] span").map(&:text)).to eq([ "she/her", "SAG-AFTRA" ])

      person.update!(pronouns: nil, union_status: "")
      get public_profile_path("danamorris")
      expect(page.at_css("[data-tags]")).to be_nil
    end
  end
end
