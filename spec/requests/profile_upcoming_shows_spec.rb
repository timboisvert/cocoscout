# frozen_string_literal: true

require "rails_helper"

# My Profile's Upcoming shows (Tim, 2026-12-15: "Just this one"): the dates a
# performer is cast in, each with a switch that keeps it off their public
# profile, under the one switch for all of them.
RSpec.describe "Upcoming shows in My Profile", type: :request do
  let(:user) { create(:user, password: "Password123!") }
  let!(:person) { create(:person, user: user, name: "Dana Morris", headline: "Comic and host") }
  let(:org) { create(:organization, :pro, name: "Blue Room Theater") }
  let(:turbo) { { "Accept" => "text/vnd.turbo-stream.html, application/json" } }

  def date!(name, days, who: person)
    production = create(:production, organization: org, name: name)
    create(:show, production: production, date_and_time: days.days.from_now, public_profile_visible: true).tap do |show|
      create(:show_person_role_assignment, show: show, assignable: who, role: create(:role, production: production, name: "Host"))
      show.finalize_casting!
    end
  end

  def page = Nokogiri::HTML(response.body)
  def row(show) = page.at_css("[data-profile-date='show-#{show.id}']")
  def switch_date(show, value, **more) = patch(update_profile_date_visibility_path(show.id, **more), params: { value: value }, headers: turbo, as: :json)

  def public_names
    get public_profile_path(person.public_key)
    page.css("[data-coming-date] h3").map { |name| name.text.squish }
  end

  before { post handle_signin_path, params: { email_address: user.email_address, password: "Password123!" } }

  it "hides one date from the public profile and keeps it on the list, to show again" do
    showcase = date!("The Friday Showcase", 5)
    reading = date!("Rehearsed Reading", 8)
    expect(public_names).to eq([ "The Friday Showcase", "Rehearsed Reading" ])

    switch_date(reading, "0")
    expect(response).to have_http_status(:ok)
    switch_date(reading, "0")
    expect(person.profile_hidden_dates.pluck(:show_id)).to eq([ reading.id ])
    expect(public_names).to eq([ "The Friday Showcase" ])

    get profile_section_path("shows")
    expect(page.css("[data-profile-date]").map { |date| date["data-profile-date"].delete_prefix("show-").to_i }).to eq([ showcase.id, reading.id ])
    expect(row(showcase).text).to include("Hide from my profile", "Confirmed by")
    expect(row(showcase).at_css("[data-hidden-tag]")).to be_nil
    expect(row(reading).text).to include("Hidden", "Show on my profile")

    switch_date(reading, "1")
    expect(public_names).to eq([ "The Friday Showcase", "Rehearsed Reading" ])
  end

  it "keeps a date hidden when they are taken off it and cast in it again" do
    reading = date!("Rehearsed Reading", 8)
    switch_date(reading, "0")
    role = reading.show_person_role_assignments.first.role
    reading.show_person_role_assignments.destroy_all
    create(:show_person_role_assignment, show: reading, assignable: person, role: role)

    expect(public_names).to be_empty
  end

  it "turns all of them off and on with the one switch, which is here and not in About you" do
    date!("The Friday Showcase", 5)
    get profile_section_path("about")
    expect(response.body).not_to include("coming_dates_visible")

    patch update_profile_visibility_path(id: person.id), params: { field: "coming_dates_visible", value: "0" }, headers: turbo, as: :json
    expect(public_names).to be_empty
    get profile_section_path("shows")
    expect(page.at_css("#upcoming-shows [data-section-header] input")["checked"]).to be_nil
  end

  it "closes the public profile when the date hidden was the only thing on it, and says so in the bar" do
    person.update!(headline: nil)
    only = date!("The Friday Showcase", 5)
    expect(PublicProfile.new(person.reload)).not_to be_waiting

    switch_date(only, "0")
    expect(PublicProfile.new(Person.find(person.id))).to be_waiting
    expect(response.body).to include('target="profile-bar-link"')
  end

  it "only hides a date they are cast in, and only on a profile of their own" do
    other = create(:person, name: "Someone Else")
    theirs = date!("Not Mine", 5, who: other)

    switch_date(theirs, "0")
    expect(response).to have_http_status(:not_found)
    switch_date(theirs, "0", id: other.id)
    expect(ProfileHiddenDate.count).to eq(0)
  end

  it "says there are none yet for someone who is cast in nothing" do
    get profile_section_path("shows")
    expect(page.at_css("[data-no-dates]").text).to include("Your upcoming shows are listed here")
    expect(page.css("[data-profile-date]")).to be_empty
  end

  it "lets a show be deleted, and moves what was hidden when a person is merged" do
    reading = date!("Rehearsed Reading", 8)
    twice = create(:person, name: "Dana Morris")
    twice.profile_hidden_dates.create!(show: reading)
    PersonMerge.new(twice, into: person).call
    expect(person.profile_hidden_dates.pluck(:show_id)).to eq([ reading.id ])

    reading.destroy!
    expect(ProfileHiddenDate.count).to eq(0)
  end
end
