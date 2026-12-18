# frozen_string_literal: true

require "rails_helper"

# What a public profile is when there is little on it (Tim, 2026-12-15, from
# screens 33 to 47 of the Profile refresh): closed while it has only a name,
# open by itself once it has more, and filling the screen whatever it has.
RSpec.describe "A public profile with little on it", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "jreed1002", public_key: "jreed1002") }

  def page = Nokogiri::HTML(response.body)
  def sign_in = post(handle_signin_path, params: { email_address: user.email_address, password: password })
  def headshot!(main: true) = person.profile_headshots.create!(is_primary: main, image: picture)

  def picture
    { io: StringIO.new(Base64.decode64("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")), filename: "me.png", content_type: "image/png" }
  end

  describe PublicProfile do
    def open? = described_class.new(person.reload).open?

    it "is closed with only a name and the Contact button on it, and opens with any one thing a visitor would see" do
      expect(person).to be_contact_button
      expect(described_class.new(person)).to have_attributes(open?: false, waiting?: true, contact?: false)

      { headline: "Comic", city: "Chicago", pronouns: "they/them", union_status: "AEA", representation: "Stewart Talent", bio: "Hello." }.each do |field, value|
        person.update!(field => value)
        expect(open?).to be(true), "#{field} should open it"
        person.update!(field => nil)
        expect(open?).to be(false), "#{field} gone should close it"
      end
    end

    it "opens with a headshot, a link, a video, a skill, a credit, or a class, and minds each section's switch" do
      headshot!
      expect(open?).to be(true)
      person.profile_headshots.destroy_all
      expect(open?).to be(false)

      { socials: [ { platform: "instagram", handle: "jreed" }, :social_media_visible ],
        profile_videos: [ { url: "https://vimeo.com/123456789" }, :videos_visible ],
        profile_skills: [ { category: "comedy_styles", skill_name: "Improv" }, :profile_skills_visible ],
        training_credits: [ { institution: "iO Theater", year_start: 2024 }, :training_credits_visible ],
        performance_credits: [ { title: "Late Lineup", role: "Host", year_start: 2025 }, :performance_credits_visible ] }.each do |list, (attributes, switch)|
        person.public_send(list).create!(attributes)
        expect(open?).to be(true), "#{list} should open it"
        person.update!(switch => false)
        expect(open?).to be(false), "#{list} switched off should close it"
        person.update!(switch => true)
        person.public_send(list).destroy_all
      end
    end

    it "opens for someone cast in a coming date, and closes when they keep those off it" do
      production = create(:production, organization: create(:organization, :pro))
      show = create(:show, production: production, date_and_time: 5.days.from_now)
      create(:show_person_role_assignment, show: show, assignable: person, role: create(:role, production: production, name: "Host"))
      show.finalize_casting!
      expect(open?).to be(true)

      person.update!(coming_dates_visible: false)
      expect(open?).to be(false)
    end

    it "is turned off, not waiting, when the performer turned it off" do
      person.update!(public_profile_enabled: false)
      expect(described_class.new(person)).to have_attributes(open?: false, waiting?: false)
    end
  end

  describe "the address while it has only a name" do
    it "says plainly that there is no public profile there, the same as one nobody has" do
      get public_profile_path("jreed1002")

      expect(response).to have_http_status(:not_found)
      expect(page.at_css("h1").text).to eq("No public profile here")
      expect(page.at_css("main section p").text.squish).to eq("Nobody has a public profile at www.example.com/jreed1002 right now.")
      expect(page.at_css("footer").text.squish).to eq("Free CocoScout pages for performers Create yours")
      expect(page.at_css("footer a")["href"]).to eq(performers_path(intent: "page"))

      get public_profile_path("nobody-at-all")
      expect(response).to have_http_status(:not_found)
      expect(page.at_css("h1").text).to eq("No public profile here")
    end

    it "tells the person whose address it is that it is not open yet, or that it is turned off" do
      sign_in
      get public_profile_path("jreed1002")
      expect(response).to have_http_status(:not_found)
      expect(page.at_css("h1").text).to eq("Your public profile is not open yet")
      expect(page.css("main section a").map { |a| [ a.text.squish, a["href"] ] }).to eq([ [ "Edit My Profile", profile_path ] ])

      person.update!(public_profile_enabled: false)
      get public_profile_path("jreed1002")
      expect(page.at_css("h1").text).to eq("Your public profile is disabled")
    end

    it "is not linked from a production's page" do
      production = create(:production, public_key: "thebigshow")
      production.talent_pool.talent_pool_memberships.create!(member: person)

      get public_profile_path("thebigshow")
      expect(response.body).to include("jreed1002")
      expect(page.css("a").map { |a| a["href"] }).not_to include(public_profile_path("jreed1002"))
    end
  end

  it "says there is nothing at the address of a production's page that is turned off" do
    create(:production, public_key: "thebigshow", public_profile_enabled: false)

    get public_profile_path("thebigshow")

    expect(response).to have_http_status(:not_found)
    expect(page.at_css("h1").text).to eq("Nothing here")
    expect(response.body).not_to include("Ready to join CocoScout", "Nobody has a public profile")
  end

  describe "My Profile while it has only a name" do
    before { sign_in }

    it "says it is not open yet, whose address it is, and what opens it, with no link to it" do
      get profile_path

      box = page.at_css("#public-profile")
      expect(box.at_css("[data-enabled-state]").text.squish).to eq("Not open yet")
      expect(box.text.squish).to include("www.example.com/jreed1002 is your address. It opens by itself when your profile has more on it than your name")
      expect(box.css("[role='menu'] [role='menuitem']").map { |item| item.text.squish }).to eq([ "Change address", "Disable my public profile" ])
      # The Share window stays on the page, closed, for when a save opens the profile.
      expect((box.css("a") + page.css("header a")).map { |a| a["href"] }).not_to include(public_profile_url("jreed1002"))
      # Turning it off now breaks no links, so the question does not say that it does.
      expect(page.at_css("#disable-public-profile").text).to include("It is not open yet, and it will stay closed")
      expect(page.at_css("#disable-public-profile").text).not_to include("stops working")
    end

    # Chosen from the dot menu on a computer, it did nothing: the menu's script took the place of the item's.
    it "keeps the script that opens the question beside the menu's own, on Disable in the dot menu" do
      get profile_path

      items = page.css("#public-profile [role='menuitem']").select { |item| item.text.squish == "Disable my public profile" }
      expect(items.map { |item| item["data-controller"] }.uniq).to eq([ "menu-item modal" ])
    end

    it "opens with a save, and says so everywhere the page says it" do
      patch update_profile_path(person), params: { person: { headline: "Comic and host" } }, as: :turbo_stream

      expect(response.body).to include("Profile saved. Your public profile is open now.")
      targets = Nokogiri::HTML(response.body).css("turbo-stream").map { |stream| stream["target"] }
      expect(targets).to include("public-profile-box", "profile-bar-link")
      expect(response.body).to include("View public profile", public_profile_url("jreed1002"))

      patch update_profile_path(person), params: { person: { city: "Chicago" } }, as: :turbo_stream
      expect(response.body).to include("Profile saved")
      expect(response.body).not_to include("is open now")
    end

    it "closes when the one section with something in it is switched off" do
      person.update!(bio: "Hello.")

      patch update_profile_visibility_path, params: { field: "bio_visible", value: "0" }, as: :turbo_stream

      expect(person.reload.bio_visible).to be(false)
      expect(response.body).to include("Not open yet")
    end

    it "does not say it is open after being turned on with only a name" do
      patch update_profile_path(person), params: { person: { public_profile_enabled: "0" }, whole_page: "1" }
      patch update_profile_path(person), params: { person: { public_profile_enabled: "1" }, whole_page: "1" }
      follow_redirect!

      expect(response.body).to include("Your public profile is enabled. It opens when there is more on it than your name.")
    end
  end

  describe "the top" do
    def top = page.at_css("[data-top]")

    it "is the name at its largest for someone with no headshot, with their words under it" do
      person.update!(name: "Elena Voss", headline: "Playwright and director", city: "Minneapolis", bio: "Elena writes plays.")

      get public_profile_path("jreed1002")

      expect(top["data-top"]).to eq("name")
      expect(top.at_css("h1")["style"]).to include("--name-phone", "--name-wide")
      expect(top.at_css("[data-headline]").text).to eq("Playwright and director · Minneapolis")
      expect(top.at_css("[data-bio]").text.strip).to eq("Elena writes plays.")
      expect(top.css("button").map { |button| button.text.squish }).to eq([ "Contact Elena", "Share" ])
    end

    it "is a larger headshot in the middle when nothing is under it but skills, and the usual one when something is" do
      headshot!
      get public_profile_path("jreed1002")
      expect(top["data-top"]).to eq("short")

      # Screens 79 and 80: skills alone stand with the words, and nowhere else.
      person.profile_skills.create!(category: "comedy_styles", skill_name: "Improv")
      get public_profile_path("jreed1002")
      expect(top["data-top"]).to eq("short")
      expect(top.at_css("#skills li").text).to eq("Improv")
      expect(page.css("#skills").size).to eq(1)
      expect(page.at_css("[data-parts]")).to be_nil

      person.training_credits.create!(institution: "Conservatory", year_start: 2022)
      get public_profile_path("jreed1002")
      expect(top.at_css("#skills")).to be_nil
      expect(page.css("[data-parts] h2").map(&:text)).to eq(%w[Training Skills])
      expect(top["data-top"]).to eq("headshot")
    end

    # Tim, 2026-12-18: a profile with a headshot and one Instagram reel was a small card in an empty page,
    # then a blank dark box far below it.
    it "has a lone phone video beside the words, showing the headshot until it plays, with no Reel section" do
      person.update!(name: "Dan McGuinness", headline: "Entertainer")
      headshot!
      person.profile_videos.create!(title: "Dan McGuinness", url: "https://www.instagram.com/reel/C7QaOrLOCgN/")

      get public_profile_path("jreed1002")

      expect(top["data-top"]).to eq("reel")
      expect(top.at_css("#reel [data-profile-reel-target='stage'] img.blur-md")).to be_present
      expect(top.at_css("#reel p").text.squish).to eq("Reel · Instagram")
      expect(page.css("h2").map(&:text)).not_to include("Reel")
      expect(page.css("#reel").size).to eq(1)
    end

    it "keeps a wide video, or a phone video with no headshot, in a Reel section, captioned by its site when it is named for the person" do
      person.update!(name: "Dan McGuinness", headline: "Entertainer")
      headshot!
      video = person.profile_videos.create!(title: "Hosting", url: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")

      get public_profile_path("jreed1002")
      expect(top["data-top"]).to eq("headshot")
      expect(page.at_css("#reel h2").text).to eq("Reel")
      expect(page.at_css("#reel p").text.squish).to start_with("Hosting · YouTube")

      person.profile_headshots.destroy_all
      video.update!(title: "Dan McGuinness", url: "https://www.instagram.com/reel/C7QaOrLOCgN/")
      get public_profile_path("jreed1002")
      expect(top["data-top"]).to eq("name")
      expect(page.at_css("#reel h2").text).to eq("Reel")
      expect(page.at_css("#reel p").text.squish).to eq("Instagram")
      expect(page.at_css("#reel [data-profile-reel-target='stage'] img")).to be_nil
    end
  end

  describe "the size of a name" do
    let(:helper) { Class.new { include PublicProfilesHelper }.new }

    it "is smaller the longer its longest word is, and goes on to a second line on a computer when the name is long" do
      expect(helper.profile_name_size("Cher")).to include("min(88px, calc(100cqw / 2.", "min(200px")
      expect(helper.profile_name_size("Bartholomew Featherstonehaugh")).to include("min(104px")
      widths = [ "Jo", "Harriet", "Featherstonehaugh" ].map { |name| helper.profile_name_size(name)[/cqw \/ ([\d.]+)/, 1].to_f }
      expect(widths).to eq(widths.sort)
      expect(helper.profile_name_size("")).to include("100cqw / 1.0")
    end
  end

  it "stacks each credit on a phone: the year, then the show, the role, and who it was with" do
    person.performance_credits.create!(title: "Harold Night", role: "Team member", location: "iO Theater", year_start: 2023, year_end: 2025)
    person.performance_credits.create!(title: "A Showcase", year_start: 2022)
    person.performance_credits.create!(title: "Open mic", year_start: 2021)

    get public_profile_path("jreed1002")

    rows = page.css("#credits [data-credits-stacked] li").map { |row| row.css("span, p").map { |part| part.text.squish } }
    expect(rows).to contain_exactly([ "2023 to 2025", "Harold Night", "Team member", "iO Theater" ], [ "2022", "A Showcase" ], [ "2021", "Open mic" ])
    # The table is the same credits where there is room for its columns.
    expect(page.css("#credits [data-credits-table] tbody tr").size).to eq(3)
    expect(page.at_css("#credits [data-credits-table]")["class"].split).to include("hidden", "md:block")
  end
end
