# frozen_string_literal: true

require "rails_helper"

# The V1.1 desktop panel (navigation canvas): the universal Messages and
# Notifications icons in both modes, no Messages nav item, no dashboard
# switcher, the organization band in production mode, and the mode switch
# at the foot of the account menu.
RSpec.describe "The desktop panel", type: :request do
  let(:user) { create(:user) }
  let!(:person) { Person.create!(email: user.email_address, name: "Tim Boisvert", user: user) }

  def sign_in
    post handle_signin_path, params: { email_address: user.email_address, password: user.password }
  end

  def panel
    Nokogiri::HTML(response.body).at_css("nav[data-v11-panel]")
  end

  context "for someone with no production access" do
    before { sign_in }

    it "has the two icons, no Messages item, no switcher, and Start producing" do
      user.notifications.create!(category: "pay", kind: "sent", title: "Your pay is on its way")
      get my_dashboard_path
      expect(panel.at_css('[data-universal-icon="messages"]')["href"]).to eq(messages_path)
      bell = panel.at_css('[data-universal-icon="notifications"]')
      expect(bell["href"]).to eq(notifications_path)
      expect(bell["aria-label"]).to eq("Notifications, 1 unread")
      coco = panel.at_css("a[data-panel-coco]")
      expect(coco["href"]).to eq(my_dashboard_path)
      expect(coco["aria-label"]).to eq("CocoScout, Home")
      expect(panel.css("a").map(&:text).map(&:squish)).not_to include("My Messages")
      expect(response.body).not_to include("Talent Dashboard", "Production Dashboard")
      expect(panel.text).to include("Start producing")
      expect(panel.at_css("[data-mode-switch]")).to be_nil
    end
  end

  context "for a manager" do
    let(:org) { Organization.create!(name: "Stars & Garters", owner: user) }

    before do
      OrganizationRole.create!(user: user, organization: org, company_role: "manager")
      org.people << person
      sign_in
    end

    it "offers Enter production mode at the foot of the account menu on My" do
      get my_dashboard_path
      switch = panel.at_css('[data-mode-switch="enter"]')
      expect(switch["href"]).to eq(manage_path)
      expect(switch.text).to include("Enter production mode", "Stars & Garters")
      expect(switch["class"]).to include("bg-pink-500")
      expect(switch["class"]).not_to include("pink-700")
    end

    it "shows the organization band and Exit production mode in Manage" do
      get manage_path
      expect(panel.text).to include("Stars & Garters", "Production mode")
      expect(panel.at_css("a[data-panel-coco]")["href"]).to eq(manage_path)
      expect(panel.at_css('[data-mode-switch="exit"]')["href"]).to eq(my_dashboard_path)
      expect(panel.at_css('[data-universal-icon="messages"]')["href"]).to eq(messages_path)
      expect(panel.css("a").map(&:text).map(&:squish)).not_to include("Messages")
    end

    # Tim, 2026-12-15: "switch to the same layout used by the my profile".
    it "gives Account settings My Profile's frame: one bar, its pages down the left, and the same person box" do
      get account_notifications_path
      page = Nokogiri::HTML(response.body)
      expect(panel).to be_nil
      expect(page.at_css("header[data-full-screen-bar] h1").text).to eq("Account settings")
      expect(page.at_css("header[data-full-screen-bar] a")["href"]).to eq(my_dashboard_path)
      side = page.at_css("[data-side-column]")
      expect(side.css("[data-section-list] a").map { |a| a.text.squish }).to eq(%w[Account Profiles Organizations Notifications])
      expect(side.at_css("a[aria-current='page']").text.squish).to eq("Notifications")
      expect(side.at_css("[data-account-menu]").text).to include("Tim Boisvert", "Enter production mode")
      get manage_path
      get account_path
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("header[data-full-screen-bar] a")["href"]).to eq(manage_path)
      expect(page.at_css("[data-side-column] [data-account-menu]").text).not_to include("Enter production mode")
    end

    # Tim, 2026-12-15: "it sends me over to the manage side. Like, what the hell?"
    it "opens the universal pages on the side the page on the screen was drawn for, whatever the browser remembers" do
      get my_dashboard_path
      expect(Nokogiri::HTML(response.body).at_css("body")["data-mode"]).to eq("my")
      get manage_path
      expect(Nokogiri::HTML(response.body).at_css("body")["data-mode"]).to eq("production")

      [ whats_new_path, messages_path, notifications_path ].each do |path|
        get path, headers: { "X-CocoScout-Mode" => "my" }
        expect(panel.text).not_to include("Production mode"), path
        get path
        expect(panel.text).to include("Production mode"), path
      end
      get account_path, headers: { "X-CocoScout-Mode" => "my" }
      expect(Nokogiri::HTML(response.body).at_css("header[data-full-screen-bar] a")["href"]).to eq(my_dashboard_path)
    end
  end
end

RSpec.describe "The phone's navigation on the website", type: :request do
  let(:user) { create(:user) }
  let!(:person) { Person.create!(email: user.email_address, name: "Tim Boisvert", user: user) }
  let(:org) { Organization.create!(name: "Stars & Garters", owner: user) }

  before do
    OrganizationRole.create!(user: user, organization: org, company_role: "manager")
    org.people << person
    post handle_signin_path, params: { email_address: user.email_address, password: user.password }
  end

  def phone_nav
    Nokogiri::HTML(response.body).at_css('[data-controller="mobile-nav"]')
  end

  it "has the icons in the top bar, no switcher, and Enter production mode at the bottom of the menu" do
    WhatsNewItem.create!(title: "One address", body: "For you.", shows_at: 1.hour.ago)
    get my_dashboard_path
    expect(phone_nav.css("[data-universal-icon]").map { |a| a["data-universal-icon"] }).to eq(%w[whats_new messages notifications])
    expect(phone_nav.text).not_to include("Talent Dashboard", "Switch dashboard")
    expect(phone_nav.at_css('[data-mode-switch="enter"]')["class"]).to include("bg-pink-500")
    expect(phone_nav.css("a").map { |a| a.text.squish }).not_to include("My Messages")
  end

  it "names the organization in the top bar in production mode, with its sheet" do
    get manage_path
    expect(phone_nav.text).to include("Stars & Garters", "Production mode", "Exit production mode")
    expect(phone_nav.at_css('[data-mobile-nav-target="orgPopup"]')).to be_present
  end
end

RSpec.describe "The mode-switch notice", type: :request do
  let(:user) { create(:user) }
  let(:org) { Organization.create!(name: "Stars & Garters", owner: user) }

  before do
    OrganizationRole.create!(user: user, organization: org, company_role: "manager")
    post handle_signin_path, params: { email_address: user.email_address, password: user.password }
  end

  it "says so, with Exit, when a link brings someone from My into production mode, and only then" do
    get my_dashboard_path
    get manage_path
    notice = Nokogiri::HTML(response.body).at_css("[data-mode-switch-notice]")
    expect(notice.text).to include("You're in production mode for", "Stars & Garters")
    expect(notice.at_css("a")["href"]).to eq(my_dashboard_path)

    get manage_path
    expect(response.body).not_to include("data-mode-switch-notice")
  end

  it "never shows on a V1 phone, which has no production mode" do
    get my_dashboard_path
    get manage_path, headers: { "User-Agent" => "Mozilla/5.0 (iPhone) Hotwire Native iOS; Turbo Native iOS" }
    expect(response.body).not_to include("data-mode-switch-notice")
  end
end
