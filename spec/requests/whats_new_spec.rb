# frozen_string_literal: true

require "rails_helper"

# What's new (Tim, 2026-12-15): the megaphone beside Messages, the card on
# Home, the list, and the launch pages.
RSpec.describe "What's new", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password, created_at: 1.year.ago, last_seen_at: 1.day.ago) }
  let!(:person) { create(:person, user: user, name: "Dana Morris") }

  def item(**given)
    WhatsNewItem.create!({ title: "One address", body: "It is at {{their address}}.", opens: "launch_page", launch_page: "public_profiles", shows_at: 1.hour.ago }.merge(given))
  end

  def page = Nokogiri::HTML(response.body)
  def home = (get my_dashboard_path; page)
  def megaphone = page.at_css("nav[data-v11-panel] [data-universal-icon='whats_new']")&.[]("aria-label")
  def sign_in(who = user) = post(handle_signin_path, params: { email_address: who.email_address, password: password })

  before { sign_in }

  it "has no megaphone, card, or button until there is something in the list for them" do
    item(shows_at: nil)
    item(shows_at: 1.day.from_now)
    expect(home.at_css("[data-whats-new-card]")).to be_nil
    expect(page.css("[data-universal-icon]").map { |icon| icon["data-universal-icon"] }.uniq).to eq(%w[messages notifications])
    get my_dashboard_path, headers: { "User-Agent" => "CocoScout/1.5 Turbo Native iOS" }
    expect(page.at_css("[data-whats-new-button]")).to be_nil

    item
    home
    expect(megaphone).to eq("What's new, 1 you haven't seen")
  end

  it "shows the card and the count on the very first visit, and the count goes once the list is opened" do
    thing = item
    expect(home.at_css("nav[data-v11-panel] [data-universal-icon='whats_new']")["href"]).to eq(whats_new_path)
    expect(megaphone).to eq("What's new, 1 you haven't seen")
    expect(page.at_css("[data-whats-new-card]").text).to include("One address", person.public_key)
    expect(WhatsNewView.find_by(user: user, whats_new_item: thing).seen_at).to be_present

    get whats_new_path
    expect(page.at_css("[data-whats-new-item]").text).to include("You haven't opened this")
    expect(home.at_css("[data-whats-new-card]")).to be_present
    expect(megaphone).to eq("What's new")
    get whats_new_path
    expect(response.body).not_to include("You haven't opened this")
  end

  it "keeps the card for its days, and the item in the list for good" do
    item(home_days: 14, shows_at: 13.days.ago)
    expect(home.at_css("[data-whats-new-card]")).to be_present
    travel 2.days
    expect(home.at_css("[data-whats-new-card]")).to be_nil
    get whats_new_path
    expect(page.css("[data-whats-new-item]").size).to eq(1)
  end

  it "puts the card away for good, and never brings an older one in its place" do
    item(title: "Older", shows_at: 2.days.ago)
    newest = item(title: "Newest")
    expect(home.at_css("[data-whats-new-card]").text).to include("Newest")
    post dismiss_whats_new_path(newest)
    expect(home.at_css("[data-whats-new-card]")).to be_nil
  end

  it "shows someone who joined later the list, with no count and no card" do
    item(shows_at: 2.days.ago)
    user.update_columns(created_at: 1.day.ago)
    expect(home.at_css("[data-whats-new-card]")).to be_nil
    expect(megaphone).to eq("What's new")
    get whats_new_path
    expect(response.body).not_to include("You haven't opened this")
  end

  it "counts a press on its way to where the button goes" do
    thing = item(second_button_text: "Open My Profile", second_place: "my_profile")
    get open_whats_new_path(thing)
    expect(response).to redirect_to("/whats-new/public-profiles")
    expect(WhatsNewView.sole.opened_at).to be_present
    get open_whats_new_path(thing, second: 1)
    expect(response).to redirect_to(profile_path)

    thing.update!(shows_at: nil)
    get open_whats_new_path(thing)
    expect(response).to redirect_to(whats_new_path)
  end

  it "keeps production teams' items out of a performer's list" do
    item(title: "For teams", audience: "production_teams")
    home
    expect(megaphone).to be_nil
    get whats_new_path
    expect(response.body).not_to include("For teams")
  end

  it "is one list on both sides for someone on a production team, with each side's own card on its Home" do
    organization = create(:organization, :pro, owner: user)
    OrganizationRole.create!(user: user, organization: organization, company_role: "manager")
    create(:production, organization: organization)
    item
    item(title: "For teams", audience: "production_teams", opens: "nothing")
    get manage_path
    follow_redirect! while response.redirect?
    expect(page.at_css("[data-whats-new-card]").text).to include("For teams")
    expect(megaphone).to eq("What's new, 2 you haven't seen")
    expect(home.at_css("[data-whats-new-card]").text).to include("One address")
    expect(megaphone).to eq("What's new, 2 you haven't seen")

    %w[my production].each do |mode|
      get whats_new_path, headers: { "X-CocoScout-Mode" => mode }
      expect(page.css("[data-whats-new-item]").map(&:text).join).to include("For teams", "One address")
    end
  end

  it "counts nothing that has been out for a month" do
    item(shows_at: 31.days.ago)
    home
    expect(megaphone).to eq("What's new")
  end

  # Tim, 2026-12-29: What's new lives in the Coco menu, not on Home.
  it "is the first tile of the app's menu, with its count, and Home has no button" do
    item
    get my_dashboard_path, headers: { "User-Agent" => "CocoScout/1.2 (30; nav 2) Hotwire Native iOS; Turbo Native iOS; bridge-components: [form menu]" }
    nav = JSON.parse(Nokogiri::HTML(response.body).at_css('[data-controller="bridge--menu"]')["data-bridge--menu-nav-value"])
    expect(nav["sections"].first["items"]).to eq([ { "id" => "whats-new", "title" => "What's new", "path" => whats_new_path, "icon" => "megaphone", "badge" => 1, "locked" => false } ])
    expect(nav["whatsNew"]).to eq("path" => whats_new_path, "count" => 1)
    expect(page.at_css("[data-whats-new-button]")).to be_nil
  end

  it "keeps the button beside Home in V1 installs of the apps, whose menu the server doesn't send" do
    item
    get my_dashboard_path, headers: { "User-Agent" => "CocoScout/1.5 Turbo Native iOS" }
    expect(page.at_css("[data-whats-new-button]").text.squish).to eq("What's new 1")
  end

  it "leaves Get the app out inside the apps, where they have it, and never says it is unopened there" do
    item(title: "CocoScout on iPhone", opens: "place", place: "app_page", button_text: "Get the app", launch_page: nil)
    item(title: "Both", opens: "place", place: "my_profile", button_text: "Open My Profile", launch_page: nil, second_button_text: "Get the app", second_place: "app_page")

    get whats_new_path, headers: { "User-Agent" => "CocoScout/1.5 Turbo Native iOS" }
    expect(response.body).to include("CocoScout on iPhone", "Open My Profile")
    expect(response.body).not_to include("Get the app")
    expect(page.css("[data-whats-new-item]").count { |entry| entry.text.include?("You haven't opened this") }).to eq(1)

    WhatsNewView.delete_all
    get whats_new_path
    expect(page.css("[data-whats-new-item]").count { |entry| entry.text.include?("Get the app") }).to eq(2)
    expect(page.css("[data-whats-new-item]").count { |entry| entry.text.include?("You haven't opened this") }).to eq(2)
  end

  it "takes nothing but plain formatting from the words" do
    thing = item(body: "<strong>Bold</strong> <img src=x onerror=alert(1)> {{their address}}")
    expect(thing.words(address: "<b>x</b>")).to include("<strong>Bold</strong>", "&lt;b&gt;x&lt;/b&gt;").and(satisfy { |html| html.exclude?("img") })
  end

  describe "a launch page" do
    it "is closed until an item that opens it is showing" do
      draft = item(shows_at: nil)
      get launch_page_path(draft.page)
      expect(response).to redirect_to(whats_new_path)

      draft.update!(shows_at: 1.minute.ago)
      get launch_page_path(draft.page)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Performers on CocoScout get a free profile page", "noindex")

      get "/whats-new/nothing-here"
      expect(response).to have_http_status(:not_found)
    end

    it "asks a signed-out visitor to sign in" do
      item
      reset!
      get "/whats-new/public-profiles"
      expect(response).to have_http_status(:found)
      expect(response.location).to include("signin")
    end

    it "offers the link only while anyone can open the profile, and says why when nobody can" do
      item
      get "/whats-new/public-profiles"
      expect(page.at_css("[data-yours]").text).to include("It opens by itself when")
      expect(response.body).not_to include("Copy the link")

      person.update!(headline: "Comic and host")
      get "/whats-new/public-profiles"
      expect(page.at_css("[data-yours]").text).to include("Yours is already started", person.public_key, "Copy the link")

      person.update!(public_profile_enabled: false)
      get "/whats-new/public-profiles"
      expect(page.at_css("[data-yours]").text).to include("turned off, so nobody can open it")
      expect(response.body).not_to include("Copy the link")
    end

    it "draws the calendar page" do
      item(launch_page: "my_calendar")
      get "/whats-new/my-calendar"
      expect(response.body).to include("Your shows, on the calendar you already use", my_calendar_sync_path)
    end
  end
end
