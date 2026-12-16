# frozen_string_literal: true

require "rails_helper"

# The profile editor, "My Profile": full screen, with one bar across the
# top (the way back, and the way out to the public profile) and its sections
# down the left of the page like a settings page's, each at its own address
# (Tim, 2026-12-14). Its Overview opens on the performer (their picture and
# what is under their name), says where the public profile lives, lists what
# is left and what each section holds, and says what the public profile shows.
RSpec.describe "The profile editor, My Profile", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris", public_key: "danamorris") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" } }

  def page = Nokogiri::HTML(response.body)

  def steps = page.css("#profile-checklist [data-step]").to_h { |step| [ step["data-step"], step["data-done"] == "true" ] }

  # What the box is for: where the public profile is, the two ways to hand
  # that address to someone, and whether it is enabled. The rare things
  # (changing the address, turning it off) are in its menu (Tim, 2026-12-14).
  describe "the Public profile box" do
    it "leads with the address, then Copy link and Share, with the rare things in its menu" do
      person.update!(headline: "Comic and host")

      get profile_path

      box = page.at_css("#public-profile")
      expect(page.at_css("title").text).to eq("My Profile")
      expect(box.at_css("h2").text).to eq("Public profile")
      address = box.at_css("a[data-address]")
      expect([ address.text.squish, address["href"], address["target"] ]).to eq([ "www.example.com/danamorris", public_profile_url("danamorris"), "_blank" ])
      expect(box.at_css("[data-copy-url-target='button']")["data-url"]).to eq(public_profile_url("danamorris"))
      expect(box.css("[data-controller='copy-url'] button").map { |button| button.text.squish }).to eq([ "Copy link", "Share" ])
      # "Public" is said once outside the menu, in the box's name: the state is "Enabled", and pressing it offers to disable it.
      state = box.at_css("button[data-enabled-state]")
      expect([ state.text.squish, state["data-modal-id"] ]).to eq([ "Enabled", "disable-public-profile" ])
      expect(box.text.gsub("Disable my public profile", "").scan("ublic").size).to eq(1)
      menu = box.css("[role='menu'] [role='menuitem']").map { |item| item.text.squish }
      expect(menu).to eq([ "Change address", "Disable my public profile" ])
      # No switch: turning it off asks first.
      expect(box.css("input[type='checkbox']")).to be_empty
      asks = page.at_css("#disable-public-profile")
      expect(asks.text.squish).to include("Disable your public profile?", "Nobody will be able to open www.example.com/danamorris", "The organizations you work with still see your profile.")
      expect(asks.at_css("form")["action"]).to eq(update_profile_path(person))
      expect(asks.at_css("input[name='person[public_profile_enabled]']")["value"]).to eq("0")
    end

    it "turns it off, and says so on the page drawn again" do
      patch update_profile_path(person), params: { person: { public_profile_enabled: "0" }, whole_page: "1" }

      expect(response).to redirect_to(profile_path)
      expect(person.reload.public_profile_enabled).to be(false)
      follow_redirect!
      expect(response.body).to include("Your public profile is disabled.")
    end

    it "says it is turned off, with one button to turn it on, and leaves every section open" do
      person.update!(public_profile_enabled: false, headline: "Comic and host")

      get profile_path

      box = page.at_css("#public-profile")
      expect(box.at_css("[data-enabled-state]").text.squish).to eq("Disabled")
      expect(box.text.squish).to include("Nobody can open www.example.com/danamorris while it is disabled. The organizations you work with still see your profile.")
      expect(box.css("button").map { |button| button.text.squish }).to eq([ "Enable my public profile" ])
      expect(box.at_css("form input[name='person[public_profile_enabled]']")["value"]).to eq("1")
      expect(page.at_css("#disable-public-profile")).to be_nil
      # Organizations see the profile either way, so it can still be changed.
      expect(page.at_css("#profile-checklist").ancestors.map { |node| node["class"].to_s.split }.flatten).not_to include("hidden")
      { "about" => "bio", "headshots" => "headshots", "resumes" => "resumes" }.each do |section, id|
        get profile_section_path(section)
        expect(page.at_css("##{id}").ancestors.map { |node| node["class"].to_s.split }.flatten).not_to include("hidden")
      end

      patch update_profile_path(person), params: { person: { public_profile_enabled: "1" }, whole_page: "1" }
      follow_redirect!
      expect(person.reload.public_profile_enabled).to be(true)
      expect(response.body).to include("Your public profile is enabled.")
    end
  end

  describe "the Overview" do
    it "opens on the performer as their public profile shows them, each word a field of its own" do
      person.update!(headline: "Comic and host", city: "Chicago")

      get profile_path

      card = page.at_css("#basic-info")
      expect(page.css("main section[id]").map { |node| node["id"] }.first).to eq("basic-info")
      expect(%w[name headline city].map { |name| card.at_css("input[name='person[#{name}]']")&.[]("value") }).to eq([ "Dana Morris", "Comic and host", "Chicago" ])
      # The name is the words themselves; the other two are fields with a label, and nothing explains them.
      expect(card.css("input[type='text']").size).to eq(3)
      expect(card.css("label").map { |label| label.text.squish }).to eq([ "What you do, in one line", "City" ])
      expect(card.text).not_to include("This is the top of your public profile")
      expect(card.ancestors("form").first["action"]).to eq(update_profile_path(person))
    end

    # Tim, 2026-12-15: an item below, pronouns first, in a window.
    it "asks for the pronouns in a window, opened by the first of the small links" do
      get profile_path

      first = page.at_css("#basic-info [data-name-details] button")
      expect([ first.text.squish, first["data-modal-id"] ]).to eq([ "Add pronouns", "pronouns-sheet" ])
      expect(page.at_css("#pronouns-sheet").ancestors("form")).to be_empty
      expect(page.at_css("#pronouns-form input[name='person[pronouns]']")).to be_present

      patch update_profile_path(person), params: { person: { pronouns: "they/them" }, whole_page: "1" }
      follow_redirect!

      expect(person.reload.pronouns).to eq("they/them")
      expect(page.at_css("#basic-info [data-pronouns]").text.squish).to eq("they/them Change")
      expect(page.at_css("#basic-info").text).not_to include("Add pronouns")
    end

    # Tim, 2026-12-14: few performers have a union or representation, so they are asked for in a window.
    it "asks for the union and who represents them in a window, and says them in one line once they are saved" do
      get profile_path

      line = page.at_css("#basic-info [data-name-details]")
      # Small links, not buttons: most performers have neither.
      expect(line.css("button").map { |link| [ link.text.squish, link["data-modal-id"] ] }).to eq([ [ "Add pronouns", "pronouns-sheet" ], [ "Add union status", "union-sheet" ], [ "Add representation", "union-sheet" ] ])
      expect(line.css("button").map { |link| link["class"] }).to all(include("text-xs"))
      sheet = page.at_css("#union-sheet")
      expect(sheet.css("label").map { |label| label.text.squish }).to eq([ "Union status", "Represented by" ])
      expect(page.at_css("#union-form")["action"]).to eq(update_profile_path(person))
      expect(sheet.ancestors("form")).to be_empty

      patch update_profile_path(person), params: { person: { union_status: "SAG-AFTRA", representation: "Stewart Talent" }, whole_page: "1" }
      follow_redirect!

      line = page.at_css("#basic-info [data-union-and-representation]")
      expect(line.at_css("p").text.squish).to eq("SAG-AFTRA · Represented by Stewart Talent")
      expect(line.css("button").map { |link| link.text.squish }).to eq([ "Change" ])
      expect(page.at_css("#union-form input[name='person[representation]']")["value"]).to eq("Stewart Talent")

      get public_profile_path("danamorris")
      expect(Nokogiri::HTML(response.body).css("[data-tags] span").map { |tag| tag.text.squish }).to eq([ "SAG-AFTRA", "Represented by Stewart Talent" ])
    end

    it "adds the headshot on the picture itself, with no button beside it" do
      get profile_path

      photo = page.at_css("#basic-info [data-main-headshot]")
      expect(photo["data-controller"]).to eq("profile-photo")
      expect(photo["data-profile-photo-url-value"]).to eq(update_profile_path(person))
      frame = photo.at_css("button[data-profile-photo-target='frame']")
      expect(frame["aria-label"]).to eq("Add your headshot")
      expect(frame.text.squish).to include("Add your headshot")
      expect(frame["data-action"]).to include("click->profile-photo#choose", "drop->profile-photo#drop")
      expect(photo.at_css("input[type='file']")["accept"]).to eq("image/jpeg,image/png")
      expect(page.css("#basic-info a")).to be_empty
    end

    it "shows the main headshot, which is pressed to change it" do
      create(:profile_headshot, :primary, :with_image, profileable: person)

      get profile_path

      frame = page.at_css("#basic-info button[data-profile-photo-target='frame']")
      expect(frame.at_css("img")).to be_present
      expect(frame["aria-label"]).to eq("Change your main headshot")
      expect(frame.text.squish).to include("Change photo")
    end

    it "saves a photo sent from the picture as the main headshot" do
      old = create(:profile_headshot, :primary, :with_image, profileable: person)
      photo = Rack::Test::UploadedFile.new(Rails.root.join("spec/fixtures/files/test_image.png"), "image/png")

      patch update_profile_path(person), params: { person: { profile_headshots_attributes: { "0" => { image: photo, category: "theatrical", is_primary: "1" } } } },
                                         headers: { "Accept" => "application/json" }

      expect(response.parsed_body["success"]).to be(true)
      expect(person.reload.profile_headshots.count).to eq(2)
      expect(person.profile_headshots.where(is_primary: true).pluck(:id)).to eq([ person.profile_headshots.where.not(id: old.id).first.id ])
    end

    it "lists what each section holds, each a way into its section, with its switch" do
      person.update!(bio: "Dana hosts the Friday showcase.", profile_skills_visible: false)
      person.performance_credits.create!(title: "Summer Roast Battle", year_start: 2026, position: 0)
      person.performance_credits.create!(title: "Late Show", year_start: 2025, position: 1)
      person.profile_skills.create!(category: "comedy", skill_name: "Crowd work")

      get profile_path

      rows = page.css("#profile-holds li a").to_h { |a| [ a["data-held"], [ a["href"], a.text.squish ] ] }
      expect(rows.keys).to eq(%w[about headshots links videos credits training skills resumes])
      expect(rows["about"]).to eq([ "/profile/about", "Bio 5 words Edit" ])
      expect(rows["credits"]).to eq([ "/profile/credits", "Credits 2 credits Edit" ])
      expect(rows["skills"]).to eq([ "/profile/skills", "Skills 1 skill Edit" ])
      expect(rows["videos"]).to eq([ "/profile/videos", "Reel and clips None yet Add" ])
      switches = page.css("#profile-holds li").to_h do |row|
        toggle = row.at_css("[data-controller='visibility-toggle']")
        [ toggle["data-visibility-toggle-field-value"], [ toggle["data-visibility-toggle-url-value"], row.at_css("input[type='checkbox']")["checked"].present? ] ]
      end
      expect(switches.keys).to eq(%w[bio_visible headshots_visible social_media_visible videos_visible performance_credits_visible training_credits_visible profile_skills_visible resumes_visible])
      expect(switches["profile_skills_visible"]).to eq([ update_profile_visibility_path(id: person.id), false ])
      expect(switches["bio_visible"]).to eq([ update_profile_visibility_path(id: person.id), true ])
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

  it "says what stays private, in words that are true whatever is switched on" do
    get profile_path

    words = page.at_css("#profile-private").text.squish
    expect(words).to include("What stays private", "Your email address and phone number are never on your public profile.", "The Contact button opens a short form, and the message comes to you here and by email.")
    expect(words).to include("Your pay, tax forms, and availability are never on your public profile.")

    person.update!(contact_button: false)
    get profile_path
    expect(page.at_css("#profile-private").text.squish).to include("A Contact button can open a short form instead. Switch it on in About you.")
  end

  describe "the sections" do
    let(:parts) do
      { "about" => %w[bio contact], "headshots" => %w[headshots], "links" => %w[social-media], "shows" => %w[upcoming-shows], "videos" => %w[videos], "credits" => %w[performance-history],
        "training" => %w[training], "skills" => %w[skills], "resumes" => %w[resumes] }
    end

    it "are listed down the left of the page, and in one row and sheet on a phone, in the public profile's order" do
      get profile_path

      labels = [ "Overview", "About you", "Headshots", "Links", "Upcoming shows", "Reel and clips", "Credits", "Training", "Skills", "Résumés", "My shows this month" ]
      paths = [ "/profile" ] + parts.keys.map { |section| "/profile/#{section}" } + [ "/profile/post" ]
      list = page.css("[data-section-list] a")
      expect(list.map { |a| [ a.text.squish, a["href"] ] }).to eq(labels.zip(paths))
      expect(page.at_css("[data-section-list] a[aria-current='page']").text.squish).to eq("Overview")
      sheet = page.css("[data-settings-sections] a")
      expect(sheet.map { |a| a["href"] }).to eq(paths)
    end

    it "each draw only their own part, at their own address" do
      every = parts.values.flatten + %w[basic-info public-profile profile-holds profile-checklist]
      get profile_path
      expect(page.css("main [id]").map { |node| node["id"] } & every).to eq(%w[basic-info profile-holds public-profile profile-checklist])

      parts.each do |section, ids|
        get profile_section_path(section)

        expect(response).to have_http_status(:ok)
        expect(page.css("main [id]").map { |node| node["id"] } & every).to eq(ids)
        expect(page.at_css("[data-section-list] a[aria-current='page']")["href"]).to eq("/profile/#{section}")
      end
    end

    it "fill the screen under one bar: the way back, and the way out to the public profile" do
      person.update!(headline: "Comic and host")

      get profile_section_path("credits")

      bar = page.at_css("header[data-full-screen-bar]")
      # An arrow back, then "My Profile" at the size of the words around it (Tim, 2026-12-14).
      expect(bar.at_css("h1").text.squish).to eq("My Profile")
      expect(bar.at_css("h1")["class"]).not_to include("coustard")
      back = bar.css("a").first
      expect([ back["href"], back["aria-label"] || back["title"], back.text.squish ]).to eq([ my_dashboard_path, "Back", "" ])
      # The way out is drawn twice, in words on a computer and shorter on a phone.
      expect(bar.css("a").map { |a| a["href"] }.uniq).to eq([ my_dashboard_path, public_profile_url("danamorris") ])
      expect(bar.css("a").map { |a| a.text.squish }.uniq - [ "" ]).to eq([ "View public profile", "View" ])
      expect(bar.css("a[href='#{public_profile_url("danamorris")}']").map { |a| a["target"] }).to all(eq("_blank"))
      # Neither the app's menu nor a menu of the editor's own: the sections are the only list.
      expect(response.body).not_to include("profile-nav")
      expect(page.css("a").map { |a| a["href"] }).not_to include(my_shows_path)
      # The sections down the left, and the person box at the bottom left.
      side = page.at_css("[data-side-column]")
      expect(side.at_css("[data-section-list]")).to be_present
      box = side.at_css("[data-account-menu]")
      expect(side.to_html.index("data-section-list")).to be < side.to_html.index("data-account-menu")
      # The same person box and menu as every other page (Tim, 2026-12-15), filled in and as wide as the list.
      words = box.text.squish
      get my_shows_path
      expect(page.at_css("nav [data-account-menu]").text.squish).to eq(words)
      expect(words).to include("Dana Morris", user.email_address, "Account settings", "Sign out")
    end

    it "goes back to production mode's home for someone who came from it" do
      organization = create(:organization)
      create(:organization_role, organization: organization, user: user, company_role: "manager")
      get manage_path

      get profile_section_path("credits")

      expect(page.at_css("header[data-full-screen-bar] a")["href"]).to eq(manage_path)
    end

    it "draws the Overview again, with what was wrong, when a save without scripts fails" do
      patch update_profile_path(person), params: { person: { name: "" } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css("header[data-full-screen-bar]")).to be_present
      expect(page.at_css("[data-section-list] a[aria-current='page']").text.squish).to eq("Overview")
      expect(page.at_css("#basic-info").text).to include("can't be blank")
    end

    it "has no way out to a public profile that is turned off" do
      person.update!(public_profile_enabled: false)

      get profile_section_path("credits")

      bar = page.at_css("header[data-full-screen-bar]")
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

  # Tim, 2026-12-14: "Is it actually being used by anyone? If it's not, we
  # want to get rid of it." Two groups of one member each, never changed
  # after the day they were made. They are removed.
  describe "groups" do
    it "are nowhere in My Profile, the account's profiles, or the account page" do
      [ profile_path, profile_section_path("credits"), account_profiles_path, my_account_path ].each do |path|
        get path
        expect(response).to have_http_status(:ok), path
        expect(response.body).not_to include("My Groups", "New Group", "Group invitations", "join a group"), path
      end
      get profile_path
      expect(page.css("[data-section-list] a").map { |link| link.text.squish }).to eq([ "Overview", "About you", "Headshots", "Links", "Upcoming shows", "Reel and clips", "Credits", "Training", "Skills", "Résumés", "My shows this month" ])
    end

    it "have no pages of their own" do
      [ "/groups", "/groups/new" ].each do |path|
        get path
        expect(response).to have_http_status(:not_found), path
      end
      expect(Rails.application.routes.url_helpers).not_to respond_to(:edit_group_path)
      expect(Rails.application.routes.url_helpers).not_to respond_to(:accept_group_invitation_path)
    end
  end

  # Résumés has two things: the résumé the profile makes (piece 7), and the
  # files the performer uploads, which stay theirs.
  describe "the Résumés section" do
    it "offers the résumé the profile makes once there is something to put on it, above the performer's own files" do
      get profile_section_path("resumes")
      card = page.at_css("#resumes [data-made-resume]")
      expect(card.text.squish).to include("The résumé your profile makes", "It is here once you have added one of them.")
      expect(card.css("a")).to be_empty

      person.profile_skills.create!(category: "comedy_styles", skill_name: "Crowd Work")
      get profile_section_path("resumes")
      card = page.at_css("#resumes [data-made-resume]")
      expect(card.text.squish).to include("never your email address or phone number", "Open it")
      # Not on the public profile yet, and it says when it is.
      expect(card.at_css("[data-made-resume-where]").text.squish).to eq("Download résumé appears on your public profile when the profile shows three or more credits and training entries in all, or when you add a file below.")
      expect(card.at_css("a")["href"]).to eq(public_profile_resume_path("danamorris"))
      expect(card.at_css("a").text.squish).to eq("Open it")
      expect(page.at_css("#resumes").text).to include("Your files")

      3.times { |n| person.performance_credits.create!(title: "Show #{n}", year_start: 2024) }
      get profile_section_path("resumes")
      expect(page.at_css("[data-made-resume-where]").text.squish).to eq("On your public profile, Download résumé gives the first file below. With no file, it gives this one.")
    end
  end

  # The "My shows this month" post (piece 10): a picture for Instagram of the
  # month's dates, drawn in the browser from what this page hands the script.
  describe "My shows this month" do
    let(:org) { create(:organization, :pro, name: "Blue Room Theater") }
    let(:production) { create(:production, organization: org, name: "The Friday Showcase") }

    def maker = page.at_css("#post[data-controller='profile-post']")

    def handed = JSON.parse(maker["data-profile-post-data-value"])

    it "hands the script the month, their name and address, and the dates they are cast in, with no role" do
      show = create(:show, production: production, date_and_time: 2.hours.from_now, public_profile_visible: true)
      create(:show_person_role_assignment, show: show, assignable: person, role: create(:role, production: production, name: "Host"))
      show.finalize_casting!

      get profile_section_path("post")

      expect(response).to have_http_status(:ok)
      expect(maker.at_css("[data-post-title]").text).to eq("My shows in #{Date.current.strftime('%B')}")
      expect(handed).to include("name" => "Dana Morris", "month" => Date.current.strftime("%B"))
      expect(handed["address"]).to end_with("/danamorris")
      expect(handed["dates"].map { |date| date.slice("key", "title", "from") }).to eq([ { "key" => "show-#{show.id}", "title" => "The Friday Showcase", "from" => "You are cast" } ])
      expect(maker["data-profile-post-data-value"]).not_to include("Host")
      expect(maker.css("[data-profile-post-target='style']").map { |style| style["data-name"] }).to eq(%w[Night Poster Photo Tour Calendar])
      expect(maker.css("[data-profile-post-target='shape']").map { |shape| shape.text.squish }).to eq(%w[Post Story])
      expect(maker.css("button").map { |button| button.text.squish }).to include("Share", "Save the picture", "Add a date of your own")
      expect(maker.at_css("[data-post-no-link]")).to be_nil
    end

    it "offers the next month, and only this month and the next" do
      get profile_section_path("post")
      other = maker.at_css("[data-post-other-month]")
      expect(other.text).to eq(Date.current.next_month.strftime("%B"))

      get other["href"]
      expect(maker.at_css("[data-post-title]").text).to eq("My shows in #{Date.current.next_month.strftime('%B')}")
      expect(maker.at_css("[data-post-other-month]").text).to eq(Date.current.strftime("%B"))

      get profile_section_path("post", month: "2031-06")
      expect(maker.at_css("[data-post-title]").text).to eq("My shows in #{Date.current.strftime('%B')}")
    end

    it "leaves their link off the picture, and says so, while the public profile is switched off" do
      person.update!(public_profile_enabled: false)

      get profile_section_path("post")

      expect(handed).to include("address" => nil, "link" => nil)
      expect(maker.at_css("[data-post-no-link]").text).to eq("Your public profile is disabled, so the picture leaves your link out.")
      expect(maker.at_css("[data-profile-post-target='said']").text.squish).to eq("Share also copies a caption, ready to paste.")
    end

    it "offers their headshots for the picture, the main one first" do
      [ [ "second", false ], [ "main", true ] ].each do |name, primary|
        person.profile_headshots.new(is_primary: primary).tap do |photo|
          photo.image.attach(io: File.open(Rails.root.join("spec/fixtures/files/test_image.png")), filename: "#{name}.png", content_type: "image/png")
          photo.save!
        end
      end

      get profile_section_path("post")

      expect(handed["pictures"].map { |picture| picture["name"] }).to eq([ "Your main headshot", "Another photo from your profile" ])
      expect(handed["pictures"].first["url"]).to start_with("/rails/active_storage/representations/proxy/")
      expect(maker.css("#post-picture [data-picture]").map { |choice| choice.text.squish }).to eq(
        [ "Your main headshot", "Another photo from your profile", "A new photo from your phone or computer", "No picture" ]
      )
    end
  end
end
