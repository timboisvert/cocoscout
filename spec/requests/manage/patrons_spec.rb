# frozen_string_literal: true

require "rails_helper"

# Ticketing → Patrons (the 1.7 plan's §3): the list, one patron's page, and
# its windows (merge, household, a note, remove details).
RSpec.describe "Patrons", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Burlesque Bingo") }
  let(:show) { create(:show, production: production, date_and_time: 3.days.ago.change(hour: 19)) }
  let(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let(:tier) { listing.ticket_tiers.create!(name: "General", price_cents: 1_800) }

  def paid_order(email:, name:, total: 3_600)
    order = TicketOrder.create!(organization: org, ticket_listing: listing, status: "paid", buyer_name: name, buyer_email: email,
                                fee_mode: "buyer", subtotal_cents: total, total_cents: total, paid_at: 4.days.ago)
    2.times { order.tickets.create!(ticket_listing: listing, ticket_tier: tier, status: "checked_in", checked_in_at: show.date_and_time, price_cents: total / 2) }
    order
  end

  let!(:maya) { paid_order(email: "maya.ellis@example.com", name: "Maya Ellis").reload.patron }
  let!(:jordan) { paid_order(email: "jordan.ellis@example.com", name: "Jordan Ellis", total: 2_000).reload.patron }

  before do
    Patrons::Figures.refresh_all!(org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  it "has a Patrons card on Ticketing home" do
    get manage_ticketing_path
    expect(response.body).to include("Patrons", "Everyone who purchased or gave", manage_patrons_path)
  end

  it "lists each patron with the last visit, dates attended, and money spent" do
    get manage_patrons_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Maya Ellis", "maya.ellis@example.com", "Jordan Ellis", "1 date attended", "$36.00", "2 patrons",
                                     "Merge with another patron", "Add to a household", "Remove details", "Name, email, or phone")
  end

  it "finds a patron by name, email, or phone, and filters to members" do
    maya.update!(phone: "(312) 555-0142")
    get manage_patrons_path(q: "jordan")
    expect(response.body).to include("Jordan Ellis")
    expect(response.body).not_to include("maya.ellis@example.com")

    get manage_patrons_path(q: "555-0142")
    expect(response.body).to include("Maya Ellis")
    expect(response.body).not_to include("jordan.ellis@example.com")

    get manage_patrons_path(who: "members")
    expect(response.body).to include("No patrons match.")
  end

  it "downloads the list" do
    get manage_patrons_path(format: :csv)
    expect(response.media_type).to eq("text/csv")
    expect(response.body).to include("Name,Emails,Phone", "Maya Ellis,maya.ellis@example.com")
  end

  it "shows one patron: totals, history, notes, contact, and what the patron holds" do
    get manage_patron_path(maya)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Maya Ellis", "A patron since", "Dates attended", "Money spent", "History", "Burlesque Bingo", "2 tickets, both used",
                                     "Open the order", "Notes from the team", "Maya may request to see what&#39;s written here.", "What Maya holds now", "Nothing now.")
  end

  it "shows a membership and a gift in the history, and the membership under what the patron holds" do
    level = org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale", discount_percent: 10)
    org.ticket_memberships.create!(level: level, holder_name: "Maya Ellis", holder_email: "maya.ellis@example.com", status: "active", paid_at: 2.months.ago,
                                   starts_on: 2.months.ago.to_date, ends_on: 10.months.from_now.to_date, price_cents: 12_000, total_cents: 13_708)
    TicketDonation.create!(organization: org, status: "paid", donor_name: "Maya Ellis", donor_email: "maya.ellis@example.com", amount_cents: 5_000, total_cents: 5_000, paid_at: 1.month.ago)
    get manage_patron_path(maya)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Joined Garter Club", "$137.08", "Open the membership", "A member through", "Gave to Stars &amp; Garters", "$50.00", "Money given", "in 1 gift")
  end

  it "adds a note with who wrote it" do
    post manage_patron_notes_path(maya), params: { body: "Likes Table 4, on the aisle." }
    expect(response).to redirect_to(manage_patron_path(maya))
    follow_redirect!
    expect(response.body).to include("Likes Table 4, on the aisle.")
    expect(maya.notes.sole.user).to eq(owner)
  end

  it "shows both records before a merge, and merges into the one chosen" do
    get manage_patron_path(maya, merge_with: jordan.id)
    expect(response.body).to include("Merge these two patrons?", "This one stays", "jordan.ellis@example.com", "Nothing changes until you merge.")

    post manage_patron_merge_path(maya), params: { other_id: jordan.id, keep: maya.id }
    expect(response).to redirect_to(manage_patron_path(maya))
    expect(Patron.where(id: jordan.id)).to be_empty
    expect(maya.reload.email_list).to contain_exactly("maya.ellis@example.com", "jordan.ellis@example.com")
    expect(maya.spent_cents).to eq(5_600)
  end

  it "searches for the other patron, never this one or another organization's" do
    other_org = create(:organization, :pro)
    TicketingProfile.for(other_org).update!(enabled: true)
    Patrons.attach!(other_org, email: "jordan@elsewhere.example", name: "Jordan Elsewhere")

    get manage_patrons_search_path(q: "ellis", except: maya.id)
    names = response.parsed_body["patrons"].map { |row| row["name"] }
    expect(names).to eq([ "Jordan Ellis" ])
  end

  it "groups a household, and takes someone out of it" do
    patch manage_patron_household_path(maya), params: { add_ids: [ jordan.id ], one_letter: "1" }
    expect(maya.reload.household).to eq(jordan.reload.household)
    expect(maya.household).to have_attributes(one_letter: true, name: "Maya and Jordan Ellis")

    get manage_patron_path(maya)
    expect(response.body).to include("Maya and Jordan Ellis", "Take out")

    patch manage_patron_household_path(maya), params: { remove_ids: [ jordan.id ] }
    expect(maya.reload.household).to be_nil
    expect(PatronHousehold.count).to eq(0)
  end

  it "removes a patron's details and keeps the orders" do
    delete manage_patron_path(maya)
    expect(response).to redirect_to(manage_patrons_path)
    expect(Patron.where(id: maya.id)).to be_empty
    expect(TicketOrder.where(buyer_email: "maya.ellis@example.com").count).to eq(1)
  end

  it "has no Patrons for an organization that doesn't use Ticketing" do
    profile.update!(enabled: false)
    TicketListing.where(organization_id: org.id).each { |one| one.ticket_orders.each { |order| order.tickets.delete_all } }
    TicketOrder.where(organization_id: org.id).delete_all
    TicketListing.where(organization_id: org.id).destroy_all

    get manage_patrons_path
    expect(response).to redirect_to(manage_ticketing_path)
  end
end

RSpec.describe "Patrons in the API", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true) } }
  let(:token) { api_key_for(org).last }
  let!(:maya) { Patrons.attach!(org, email: "maya.ellis@example.com", name: "Maya Ellis") }
  let!(:jordan) { Patrons.attach!(org, email: "jordan.ellis@example.com", name: "Jordan Ellis") }

  it "lists patrons, finds one by email or name, and shows one" do
    api_get "/v1/patrons", token: token
    expect(json["data"].map { |row| row["name"] }).to contain_exactly("Maya Ellis", "Jordan Ellis")

    api_get "/v1/patrons", token: token, params: { email: "Maya.Ellis@example.com" }
    expect(json["data"].sole).to include("id" => maya.id, "emails" => [ "maya.ellis@example.com" ], "spent_cents" => 0, "member" => false)

    api_get "/v1/patrons", token: token, params: { q: "jordan" }
    expect(json["data"].sole["id"]).to eq(jordan.id)

    api_get "/v1/patrons/#{maya.id}", token: token
    expect(json).to include("id" => maya.id, "name" => "Maya Ellis")
  end

  it "never shows another organization's patron" do
    other = create(:organization, :pro)
    TicketingProfile.for(other).update!(enabled: true)
    theirs = Patrons.attach!(other, email: "priya.raman@example.com", name: "Priya Raman")
    api_get "/v1/patrons/#{theirs.id}", token: token
    expect(response).to have_http_status(:not_found)
  end
end
