# frozen_string_literal: true

require "rails_helper"

# Your account (the 1.7 plan): a buyer's own page for one organization,
# signed in to with an emailed 6-digit code.
RSpec.describe "Your account", type: :request do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Winter Follies") }
  let(:show) { create(:show, production: production, date_and_time: 9.days.from_now.change(hour: 20)) }
  let(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let(:tier) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }

  def order_for(email, name, on: listing)
    order = TicketOrder.create!(organization: org, ticket_listing: on, status: "paid", buyer_name: name, buyer_email: email,
                                fee_mode: "buyer", subtotal_cents: 4_000, total_cents: 4_000, paid_at: 1.day.ago)
    2.times { order.tickets.create!(ticket_listing: on, ticket_tier: on.ticket_tiers.first || tier, status: "valid", price_cents: 2_000) }
    order
  end

  def sign_in_as(email)
    perform_enqueued_jobs { post tickets_account_code_path(org: "starsandgarters"), params: { email: email } }
    code = ActionMailer::Base.deliveries.last.subject[/\d{6}/]
    post tickets_account_verify_path(org: "starsandgarters"), params: { email: email, code: code }
  end

  before { tier }

  it "asks for the email address, then the code in six boxes" do
    get tickets_account_path(org: "starsandgarters")
    expect(response.body).to include("Your account", "Sign in to your account", "We'll email you a 6-digit code, so there's no password.", "Email me a code")

    perform_enqueued_jobs { post tickets_account_code_path(org: "starsandgarters"), params: { email: "Maya.Ellis@example.com" } }
    expect(response).to redirect_to(tickets_account_path(org: "starsandgarters", email: "maya.ellis@example.com"))
    follow_redirect!
    expect(response.body).to include("Enter your code", "maya.ellis@example.com", "It works for 15 minutes.", "Continue", "Send a new code", "Use a different email")
    expect(response.body.scan('data-code-field-target="cell"').size).to eq(6)
  end

  it "refuses a wrong code and stays on the code step" do
    perform_enqueued_jobs { post tickets_account_code_path(org: "starsandgarters"), params: { email: "maya.ellis@example.com" } }
    code = ActionMailer::Base.deliveries.last.subject[/\d{6}/]
    post tickets_account_verify_path(org: "starsandgarters"), params: { email: "maya.ellis@example.com", code: code == "111111" ? "222222" : "111111" }
    expect(response).to redirect_to(tickets_account_path(org: "starsandgarters", email: "maya.ellis@example.com"))
    follow_redirect!
    expect(response.body).to include("not the code we sent", "Enter your code")
  end

  it "shows upcoming tickets, past orders, and the membership, for the email that signed in only" do
    mine = order_for("maya.ellis@example.com", "Maya Ellis")
    past_show = create(:show, production: production, date_and_time: 40.days.ago.change(hour: 20))
    past_listing = TicketListing.create!(show: past_show, status: "on_sale", title: "Late Night Cabaret")
    past_listing.ticket_tiers.create!(name: "General", price_cents: 2_000)
    order_for("maya.ellis@example.com", "Maya Ellis", on: past_listing)
    theirs = order_for("jordan.ellis@example.com", "Jordan Ellis")
    level = org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale", discount_percent: 10)
    org.ticket_memberships.create!(level: level, holder_name: "Maya Ellis", holder_email: "maya.ellis@example.com", status: "active", paid_at: 2.months.ago,
                                   starts_on: 2.months.ago.to_date, ends_on: 10.months.from_now.to_date, price_cents: 12_000, total_cents: 13_708)

    sign_in_as("maya.ellis@example.com")
    expect(response).to redirect_to(tickets_account_path(org: "starsandgarters"))
    follow_redirect!
    expect(response.body).to include("Your account at Stars &amp; Garters", "Maya Ellis · maya.ellis@example.com", "Upcoming tickets", "Winter Follies", "2 tickets",
                                     "See your tickets", tickets_order_path(token: mine.token), "Past orders", "Late Night Cabaret, 2 tickets", "$40.00",
                                     "Garter Club, for a year", "$137.08", "Membership", "Member through", "10% off tickets",
                                     "Your perks apply when you purchase tickets signed in.", "Purchase tickets", "You stay signed in on this device for 30 days.", "Sign out")
    expect(response.body).not_to include(theirs.token, "jordan.ellis@example.com")

    delete tickets_account_signout_path(org: "starsandgarters")
    follow_redirect!
    expect(response.body).to include("Sign in to your account")
  end

  it "has a Your account link at the top of a ticket page and on the box office page" do
    get tickets_box_office_path(org: "starsandgarters")
    expect(response.body).to include("data-your-account-link", tickets_account_path(org: "starsandgarters"))
    get tickets_members_path(org: "starsandgarters")
    expect(response.body).to include("data-your-account-link")
  end

  it "keeps a browser that came in by a membership's link out of the account until it proves the email" do
    level = org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale")
    membership = org.ticket_memberships.create!(level: level, holder_name: "Maya Ellis", holder_email: "maya.ellis@example.com", status: "active", paid_at: Time.current,
                                                starts_on: Date.current, ends_on: 1.year.from_now.to_date, price_cents: 12_000)
    order_for("maya.ellis@example.com", "Maya Ellis")
    get tickets_membership_path(token: membership.token)
    expect(response).to have_http_status(:ok)

    get tickets_account_path(org: "starsandgarters")
    expect(response.body).to include("Sign in to your account")
    expect(response.body).not_to include("Upcoming tickets")
  end
end
