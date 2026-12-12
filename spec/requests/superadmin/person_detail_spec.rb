# frozen_string_literal: true

require "rails_helper"

# The superadmin person page shows which organizations someone belongs to,
# how, and a short history from the records the app keeps (Tim, 2026-12-12:
# "We'd love to see which organizations this person belongs to. Some kind of
# limited history of their person object would be good here").
RSpec.describe "Superadmin person page", type: :request do
  let(:admin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first) }
  let(:user) { create(:user, email_address: "rowan@example.com") }
  let(:person) { create(:person, name: "Rowan Vale", email: "rowan@example.com", user: user) }

  def sign_in(account)
    create(:person, user: account, email: account.email_address).tap { |p| account.update!(default_person: p) }
    post handle_signin_path, params: { email_address: account.email_address, password: "Password123!" }
  end

  def section(id)
    Nokogiri::HTML(response.body).at_css("##{id}")
  end

  def rows
    section("person-organizations").css("li").map do |li|
      [ li.at_css("a").text.strip, li.css("span").map { |s| s.text.strip } ]
    end
  end

  it "lists each organization once with every way the person is tied to it, team ties first" do
    owned = create(:organization, name: "Vale Players", owner: user)
    venue = create(:organization, name: "Stars Hall")
    shop = create(:organization, name: "Corner Comedy")

    create(:organization_role, user: user, organization: venue, company_role: "viewer",
                               access_roles: [ "box_office" ], module_grants: OrganizationAccess.grants_for_roles([ "box_office" ]))
    create(:organization_staff_member, organization: venue, person: person)
    venue.people << person
    production = create(:production, organization: venue, name: "The Holly Problem")
    create(:show_person_role_assignment, show: create(:show, production: production), assignable: person)

    listing = create(:ticket_listing, organization: shop)
    create(:ticket_order, ticket_listing: listing, status: "paid", paid_at: 1.day.ago, buyer_email: "ROWAN@example.com")
    Follower.create!(organization: shop, email: "rowan@example.com", status: "subscribed")

    sign_in(admin)
    get person_detail_path(person)
    expect(response).to have_http_status(:ok)

    expect(rows.map(&:first)).to eq([ "Vale Players", "Stars Hall", "Corner Comedy" ])
    expect(rows.to_h["Vale Players"]).to eq([ "Owner" ])
    expect(rows.to_h["Stars Hall"]).to eq([ "Box office", "Staff", "Cast in The Holly Problem", "In Contacts" ])
    expect(rows.to_h["Corner Comedy"]).to eq([ "Purchased tickets", "Follower" ])
    expect(section("person-organizations").to_html).to include(organization_detail_path(owned))
  end

  it "says so when the person isn't tied to any organization and has no account" do
    loner = create(:person, name: "Sam Lone", email: "sam@example.com")

    sign_in(admin)
    get person_detail_path(loner)

    expect(section("person-organizations").text).to include("This person isn't connected to any organization.")
    expect(section("person-account-story").text).to include("This person has no account.")
  end

  it "tells how the account began without guessing who made it" do
    unclaimed = User.create_unclaimed!(email_address: "kit@example.com")
    unclaimed.update_columns(created_at: Time.zone.parse("2026-12-01 10:00"))
    kit = create(:person, name: "Kit Moss", email: "kit@example.com", user: unclaimed)
    kit.update_columns(created_at: Time.zone.parse("2026-11-01 10:00"))

    sign_in(admin)
    get person_detail_path(kit)

    expect(section("person-account-story").text.squish).to eq(
      "The account was made on December 1, 2026, and nobody has signed in to it yet. " \
      "The person record was made earlier, on November 1, 2026."
    )
  end

  it "shows recent history newest first, leaves out impersonation, and keeps it short" do
    person.update_columns(created_at: 30.days.ago)
    user.update_columns(created_at: 30.days.ago)
    venue = create(:organization, name: "Stars Hall")
    create(:organization_staff_member, organization: venue, person: person).update_columns(created_at: 2.days.ago)
    user.sessions.create!(user_agent: "Mozilla/5.0 (Macintosh) Safari/605", sign_in_method: "code")
        .update_columns(created_at: 1.hour.ago)
    user.sessions.create!(user_agent: "Mozilla/5.0 (Macintosh) Chrome/120", impersonator_user_id: admin.id)
    20.times do |i|
      Follower.create!(organization: create(:organization), email: "rowan@example.com", status: "subscribed")
              .update_columns(created_at: (10 + i).days.ago)
    end

    sign_in(admin)
    get person_detail_path(person)

    entries = section("person-history").css("li span").map { |s| s.text.strip }
    expect(entries.first).to eq("Signed in on Safari on Mac with an emailed code.")
    expect(entries.second).to eq("Stars Hall added this person to its staff.")
    expect(entries.join(" ")).not_to include("Chrome")
    expect(entries.size).to be <= SuperadminPersonProfile::HISTORY_LIMIT
    expect(entries.count { |e| e.start_with?("Became a follower") }).to eq(SuperadminPersonProfile::PER_SOURCE)
    expect(entries).to include("The account was made.", "The person record was made.")
  end

  it "stays superadmin-only" do
    sign_in(create(:user))
    get person_detail_path(person)
    expect(response).to redirect_to(my_dashboard_path)
  end
end
