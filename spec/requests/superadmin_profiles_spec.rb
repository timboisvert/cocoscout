# frozen_string_literal: true

require "rails_helper"

# Superadmin → Profiles (Tim, 2026-12-18: "I wanna know who's using the
# feature"): who is changing their profile, how many people do each day, and
# whether profiles are growing. The profile editor records each save
# (ProfileEditDay), a day per person.
RSpec.describe "Superadmin Profiles: who is using them", type: :request do
  let(:superadmin_user) { create(:user, email_address: "boisvert@gmail.com", password: "Password123!") }
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, email: user.email_address, name: "Dana Morris", public_key: "danamorris") }

  def sign_in(as) = post(handle_signin_path, params: { email_address: as.email_address, password: "Password123!" })

  def page = Nokogiri::HTML(response.body)

  describe "what the profile editor records" do
    before { sign_in(user) }

    it "records one day for a person however often they save, with each part they changed" do
      patch update_profile_path(person), params: { person: { pronouns: "they/them" }, whole_page: "1" }
      patch update_profile_path(person), params: { person: { public_profile_enabled: "0" }, whole_page: "1" }
      patch update_profile_visibility_path, params: { field: "bio_visible", value: "0" }

      day = ProfileEditDay.find_by!(person: person)
      expect(ProfileEditDay.count).to eq(1)
      expect(day.day).to eq(Date.current)
      expect(day.saves).to eq(3)
      expect(day.sections).to eq(%w[about switch visibility])
    end

    it "records nothing for opening the editor" do
      get profile_path

      expect(ProfileEditDay.count).to eq(0)
    end
  end

  describe "the report" do
    let(:today) { Date.new(2026, 12, 20) }
    let(:other) { create(:person, name: "Sam Lee") }
    let(:reviewer) { create(:person, name: "App Review", email: "review@#{SuperadminController::DEMO_EMAIL_DOMAIN}") }

    before do
      ProfileEditDay.create!(person: person, day: today, sections: %w[headshots skills], saves: 2)
      ProfileEditDay.create!(person: person, day: today - 3, sections: %w[skills], saves: 1)
      ProfileEditDay.create!(person: other, day: today - 3, sections: %w[links], saves: 0)
      ProfileEditDay.create!(person: other, day: today - 40, sections: %w[links], saves: 0)
      ProfileEditDay.create!(person: reviewer, day: today, sections: %w[about], saves: 1)
    end

    it "counts people, not saves, and leaves the App Review accounts out" do
      report = ProfileUsageReport.new(today: today, days: 30)

      expect(report.editing(1)).to eq(1)
      expect(report.editing(7)).to eq(2)
      expect(report.editing_before(30)).to eq(1)
      expect(report.editing_by_day.slice("2026-12-17", "2026-12-18", "2026-12-20")).to eq("2026-12-17" => 2, "2026-12-18" => 0, "2026-12-20" => 1)
      expect(report.editing_by_day.size).to eq(30)
      expect(report.sections).to eq([ [ "Skills", 1 ], [ "Headshots", 1 ], [ "Links", 1 ] ].sort_by { |name, n| [ -n, name ] })
      expect(report.editors.map { |row| [ row[:person].name, row[:last_day], row[:days], row[:sections] ] })
        .to eq([ [ "Dana Morris", today, 2, %w[Headshots Skills] ], [ "Sam Lee", today - 3, 1, %w[Links] ] ])
    end

    it "adds the new profiles of each day up to every profile there is" do
      report = ProfileUsageReport.new(days: 30)

      expect(report.new_by_day[Date.current.iso8601]).to eq(report.total)
      expect(report.total_by_day.values.last).to eq(report.total)
    end
  end

  describe "the page" do
    it "opens on who is using profiles: the tiles, three charts, the parts, and the people" do
      ProfileEditDay.create!(person: person, day: Date.current, sections: %w[headshots], saves: 1)
      sign_in(superadmin_user)

      get profiles_monitor_path

      expect(response).to have_http_status(:ok)
      expect(page.at_css("[data-profile-tiles]").text.squish).to start_with("Changed their profile today 1")
      expect(page.css("[data-tabs-target='tab']").map { |tab| tab.text.squish }).to eq([ "Who is using profiles", "Completeness", "Participation" ])
      expect(page.css("[data-profile-usage] [data-controller='line-chart']").size).to eq(3)
      expect(page.at_css("[data-profile-sections]").text.squish).to end_with("Headshots1")
      row = page.at_css("[data-profile-editors] tbody tr")
      expect(row.text.squish).to eq("Dana Morris Today 1 Headshots Not open")
      expect(response.body).not_to include("Recent Profiles")
    end

    it "looks at 30 days, 90 days, or a year" do
      sign_in(superadmin_user)

      get profiles_monitor_path(days: 90)

      expect(page.at_css("[data-profile-usage] [aria-current='true']").text).to eq("90 days")
      expect(JSON.parse(page.at_css("[data-controller='line-chart']")["data-line-chart-data-value"]).size).to eq(90)
    end

    it "is not for anyone else" do
      sign_in(user)

      get profiles_monitor_path

      expect(response).not_to have_http_status(:ok)
    end
  end
end
