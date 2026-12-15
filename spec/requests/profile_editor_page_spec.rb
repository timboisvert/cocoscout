# frozen_string_literal: true

require "rails_helper"

# The profile editor, "My profile": full screen, with one bar across the
# top (the way back, and the way out to the public profile) and its sections
# down the left of the page like a settings page's, each at its own address
# (Tim, 2026-12-14). Its Overview opens on the performer (their picture and
# what is under their name), says where the public profile lives, lists what
# is left and what each section holds, and says what the public profile shows.
RSpec.describe "The profile editor, My profile", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris", public_key: "danamorris") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" } }

  def page = Nokogiri::HTML(response.body)

  def steps = page.css("#profile-checklist [data-step]").to_h { |step| [ step["data-step"], step["data-done"] == "true" ] }

  describe "the header" do
    it "says whose page it is and where it lives, with the ways out to it" do
      get profile_path

      header = page.at_css("#public-profile")
      expect(page.at_css("title").text).to eq("My profile")
      expect(header.at_css("h2").text).to eq("Public profile")
      live = header.css("[data-profile-visibility-target='content']").first
      expect(live.text.squish).to include("Live at", "/danamorris", "Changes save as you make them.")
      expect(live["class"]).not_to include("hidden")
      expect(header.at_css("[data-profile-visibility-target='off']")["class"]).to include("hidden")
      expect(header.at_css("[data-copy-url-target='button']")["data-url"]).to eq(public_profile_url("danamorris"))
      expect(header.css("button").map { |button| button.text.squish }).to include("Copy link", "Share", "Change address")
      expect(header.at_css("input[type='checkbox'][name='person[public_profile_enabled]']")).to be_present
    end

    it "says the page is off and hides the ways to share it, and leaves every section open, while it is off" do
      person.update!(public_profile_enabled: false)

      get profile_path

      header = page.at_css("#public-profile")
      off = header.at_css("[data-profile-visibility-target='off']")
      expect(off.text.squish).to include("Your public profile is turned off, so nobody can open it. The organizations you work with still see your profile.")
      expect(off["class"]).not_to include("hidden")
      header.css("[data-profile-visibility-target='content']").each { |piece| expect(piece["class"]).to include("hidden") }
      # Organizations see the profile either way, so it can still be changed.
      expect(page.css("[data-profile-visibility-target='sections'], [data-profile-visibility-target='menuItems']")).to be_empty
      expect(page.at_css("#profile-checklist").ancestors.map { |node| node["class"].to_s.split }.flatten).not_to include("hidden")
      { "about" => "bio", "headshots" => "headshots", "resumes" => "resumes" }.each do |section, id|
        get profile_section_path(section)
        expect(page.at_css("##{id}").ancestors.map { |node| node["class"].to_s.split }.flatten).not_to include("hidden")
      end
    end
  end

  describe "the Overview" do
    it "opens on the performer: their picture, and the fields for what is under their name" do
      person.update!(headline: "Comic and host", city: "Chicago")

      get profile_path

      card = page.at_css("#basic-info")
      expect(page.css("main section[id]").map { |node| node["id"] }.first).to eq("basic-info")
      expect(%w[name headline city pronouns union_status].map { |name| card.at_css("input[name='person[#{name}]']")&.[]("value") }).to eq([ "Dana Morris", "Comic and host", "Chicago", nil, nil ])
      expect(card.css("a").map { |a| [ a.text.squish, a["href"] ] }).to eq([ [ "Add a headshot", "/profile/headshots" ] ])
      expect(card.ancestors("form").first["action"]).to eq(update_profile_path(person))
    end

    it "counts their photos on the way to them, and shows the main one" do
      create(:profile_headshot, :primary, :with_image, profileable: person)

      get profile_path

      card = page.at_css("#basic-info")
      expect(card.at_css("img")["alt"]).to eq("Your main headshot")
      expect(card.css("a").map { |a| a.text.squish }).to eq([ "Photos (1)" ])
    end

    it "lists what each section holds, each a way into its section, and says which are switched off" do
      person.update!(bio: "Dana hosts the Friday showcase.", profile_skills_visible: false)
      person.performance_credits.create!(title: "Summer Roast Battle", year_start: 2026, position: 0)
      person.performance_credits.create!(title: "Late Show", year_start: 2025, position: 1)
      person.profile_skills.create!(category: "comedy", skill_name: "Crowd work")

      get profile_path

      rows = page.css("#profile-holds li a").to_h { |a| [ a["data-held"], [ a["href"], a.text.squish ] ] }
      expect(rows.keys).to eq(%w[about headshots links videos credits training skills resumes])
      expect(rows["about"]).to eq([ "/profile/about", "About you A bio of 5 words" ])
      expect(rows["credits"]).to eq([ "/profile/credits", "Credits 2 credits" ])
      expect(rows["skills"]).to eq([ "/profile/skills", "Skills 1 skill Switched off" ])
      expect(rows["videos"]).to eq([ "/profile/videos", "Videos None yet" ])
    end
  end

  describe "the list of what is left" do
    it "starts with nothing done, and each step leads to its section of the editor" do
      get profile_path

      expect(page.at_css("#profile-checklist h2").text).to eq("0 of 7 done")
      expect(steps.keys).to eq(%w[headshot headline video bio credit skills resume])
      expect(steps.values).to all(be(false))
      links = page.css("#profile-checklist a").to_h { |a| [ a["aria-label"], a["href"] ] }
      expect(links).to eq("Add a headshot" => "/profile/headshots", "Add one line about what you do" => "/profile#basic-info", "Add a reel or a clip" => "/profile/videos",
                          "Add a few words about you" => "/profile/about", "Add a credit" => "/profile/credits", "Add your skills" => "/profile/skills",
                          "Add a résumé" => "/profile/resumes")
      links.each_value do |path|
        get path.split("#").first
        expect(response).to have_http_status(:ok)
      end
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

      expect(page.at_css("#profile-checklist").text.squish).to include("7 of 7 done", "Your profile has everything on this list.")
      expect(page.css("#profile-checklist a")).to be_empty
    end
  end

  it "says what the public profile shows, in words that are true whatever is switched on" do
    get profile_path

    words = page.at_css("#profile-shows").text.squish
    expect(words).to include("Your email and phone are on your public profile only while Show Contact Information is turned on.")
    expect(words).to include("Your pay, tax forms, and availability are never on your public profile.")
  end

  describe "the sections" do
    let(:parts) do
      { "about" => %w[bio contact], "headshots" => %w[headshots], "links" => %w[social-media], "videos" => %w[videos], "credits" => %w[performance-history],
        "training" => %w[training], "skills" => %w[skills], "resumes" => %w[resumes], "groups" => %w[groups] }
    end

    it "are listed down the left of the page, and in one row and sheet on a phone, in the public profile's order" do
      get profile_path

      labels = [ "Overview", "About you", "Headshots", "Links", "Videos", "Credits", "Training", "Skills", "Résumés", "Groups" ]
      paths = [ "/profile" ] + parts.keys.map { |section| "/profile/#{section}" }
      list = page.css("[data-section-list] a")
      expect(list.map { |a| [ a.text.squish, a["href"] ] }).to eq(labels.zip(paths))
      expect(page.at_css("[data-section-list] a[aria-current='page']").text.squish).to eq("Overview")
      sheet = page.css("[data-settings-sections] a")
      expect(sheet.map { |a| a["href"] }).to eq(paths)
    end

    it "each draw only their own part, at their own address" do
      every = parts.values.flatten + %w[basic-info public-profile profile-holds profile-checklist]
      get profile_path
      expect(page.css("main [id]").map { |node| node["id"] } & every).to eq(%w[basic-info public-profile profile-holds profile-checklist])

      parts.each do |section, ids|
        get profile_section_path(section)

        expect(response).to have_http_status(:ok)
        expect(page.css("main [id]").map { |node| node["id"] } & every).to eq(ids)
        expect(page.at_css("[data-section-list] a[aria-current='page']")["href"]).to eq("/profile/#{section}")
      end
    end

    it "fill the screen under one bar: the way back, and the way out to the public profile" do
      get profile_section_path("credits")

      bar = page.at_css("header[data-profile-bar]")
      expect(bar.at_css("h1").text.squish).to eq("My profile")
      # Each is drawn twice, in words on a computer and shorter on a phone.
      expect(bar.css("a").map { |a| a["href"] }.uniq).to eq([ my_dashboard_path, public_profile_url("danamorris") ])
      expect(bar.css("a").map { |a| a.text.squish }.uniq - [ "" ]).to eq([ "Home", "View public profile", "View" ])
      expect(bar.css("a[href='#{public_profile_url("danamorris")}']").map { |a| a["target"] }).to all(eq("_blank"))
      expect(bar.at_css("[data-copy-url-target='button']")["data-url"]).to eq(public_profile_url("danamorris"))
      # Neither the app's menu nor a menu of the editor's own: the sections are the only list.
      expect(response.body).not_to include("profile-nav")
      expect(page.css("a").map { |a| a["href"] }).not_to include(my_shows_path)
      # The sections down the left, and at the bottom left whose profile this is.
      side = page.at_css("[data-profile-side]")
      expect(side.at_css("[data-section-list]")).to be_present
      expect(side.at_css("[data-profile-person]").text.squish).to eq("DM Dana Morris www.example.com/danamorris")
      expect(side.to_html.index("data-section-list")).to be < side.to_html.index("data-profile-person")
    end

    it "goes back to production mode's home for someone who came from it" do
      organization = create(:organization)
      create(:organization_role, organization: organization, user: user, company_role: "manager")
      get manage_path

      get profile_section_path("credits")

      expect(page.at_css("header[data-profile-bar] a")["href"]).to eq(manage_path)
    end

    it "draws the Overview again, with what was wrong, when a save without scripts fails" do
      patch update_profile_path(person), params: { person: { name: "" } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css("header[data-profile-bar]")).to be_present
      expect(page.at_css("[data-section-list] a[aria-current='page']").text.squish).to eq("Overview")
      expect(page.at_css("#basic-info").text).to include("can't be blank")
    end

    it "has no way out to a public profile that is turned off" do
      person.update!(public_profile_enabled: false)

      get profile_section_path("credits")

      bar = page.at_css("header[data-profile-bar]")
      expect(bar.css("a").map { |a| a["href"] }.uniq).to eq([ my_dashboard_path ])
      expect(bar.at_css("[data-profile-bar-links]")).to be_nil
    end

    it "open for another of the account's profiles at that profile's own addresses" do
      stage = create(:person, user: user, name: "Dana Danger", email: "stage@example.com")

      get edit_profile_section_path(stage, "credits")

      expect(response).to have_http_status(:ok)
      expect(page.css("[data-section-list] a").map { |a| a["href"] }).to include("/profile/#{stage.id}", "/profile/#{stage.id}/credits", "/profile/#{stage.id}/skills")
      expect(page.at_css("form#performance-history-form")["action"]).to eq(update_profile_path(stage))
    end

    it "do not open for a section that does not exist" do
      get "/profile/secrets"

      expect(page.at_css("#performance-history")).to be_nil
      expect(response).not_to have_http_status(:ok)
    end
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
