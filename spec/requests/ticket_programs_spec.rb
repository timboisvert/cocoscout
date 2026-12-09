# frozen_string_literal: true

require "rails_helper"

# "Seasons, memberships, and groups" (Tim, 2026-12-09): the one page for
# what is sold around the tickets, behind one card on Ticketing's home.
RSpec.describe "Seasons, memberships, and groups", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview") } }
  let!(:location) { create(:location, organization: org, name: "Main Stage") }
  let(:production) { create(:production, organization: org, name: "Our Town") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let!(:general) { setup.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 200, position: 0) }
  let!(:shows) { [ 20, 21 ].map { |days| create(:show, production: production, location: location, date_and_time: days.days.from_now.change(hour: 19)) } }
  let(:listings) { ProductionTicketingDates.sync!(setup); shows.map { |show| TicketListing.find_by!(show: show) } }
  let(:tier) { listings.first.ticket_tiers.find_by!(source_tier_id: general.id) }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  it "says what each program is when nothing is sold yet, and Ticketing's home has one card for it" do
    get manage_ticketing_path
    body = Nokogiri::HTML(response.body)
    expect(response.body).to include("Seasons, memberships, and groups", "Season subscriptions, multi-show passes, memberships, and group sales", manage_ticket_programs_path)
    expect(body.css("a[href='#{manage_ticket_memberships_path}']")).to be_empty

    get manage_ticket_programs_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("What you sell around your tickets", "Find someone",
                                     "Seasons", "A subscription to a year of productions", "No season yet", "New season",
                                     "Memberships", "A paid year (or less) of perks", "No levels yet", "Levels and members",
                                     "Multi-show passes", "Several shows sold together", "No multi-show passes yet", "New multi-show pass",
                                     "Group sales", "A block of seats held on an invoice", "No groups are coming", "Hold seats for a group",
                                     "Nobody holds a season", "None are up for renewal", "No blocks are held")
    expect(response.body).not_to include("Waiting on you")
  end

  it "lists every program with its numbers, what is waiting, and finds a person in any of them" do
    # A season with a subscriber who requested other seats for the next one.
    old = org.ticket_passes.create!(name: "2026 Season", kind: "subscription", status: "draft")
    season = org.ticket_passes.create!(name: "2027 Season", kind: "subscription", status: "draft", renews_from: old, renewal_closes_at: 20.days.from_now)
    old.subscriptions.create!(organization: org, status: "renewal_open", buyer_name: "Dana Whitfield", buyer_email: "dana@example.com", quantity: 2,
                              renewal_pass: season, seat_request: "Closer to the aisle.", seat_requested_at: Time.current)
    # A multi-show pass.
    post manage_ticket_passes_path, params: { ticket_pass: { name: "Both Nights", price: "30", split: "regular_price", status: "on_sale",
                                                              pass_shows_attributes: listings.each_with_index.to_h { |listing, i| [ i.to_s, { ticket_tier_id: listing.ticket_tiers.first.id } ] } } }
    expect(org.ticket_passes.find_by!(name: "Both Nights").pass_shows.count).to eq(2)
    # A membership level and a member.
    level = org.ticket_membership_levels.create!(name: "Patron", price_cents: 15_000, status: "on_sale", discount_percent: 15)
    member = org.ticket_memberships.create!(level: level, holder_name: "Marcus Okafor", holder_email: "marcus@example.com", status: "active", paid_at: Time.current,
                                            starts_on: Date.current, ends_on: Date.current + 10, price_cents: 15_000)
    # A group whose block is released in two days.
    group = TicketGroupBooking.create!(ticket_listing: listings.first, ticket_tier: tier, name: "Lincoln High", contact_name: "Ms. Alvarez", contact_email: "alvarez@example.com",
                                       seat_count: 40, comp_count: 4, price_cents: 1_500, due_on: Date.current + 1, release_on: Date.current + 2)

    get manage_ticketing_path
    expect(response.body).to include("1 subscriber, 1 member, and 1 group")

    get manage_ticket_programs_path
    expect(response.body).to include("2027 Season", "1 invited to renew and not yet renewed", "2026 Season", "1 subscriber",
                                     "Patron", "$150.00 per year", "1 member", "1 up for renewal in the next 30 days",
                                     "Lincoln High", "44 seats", "Our Town", "invoice not yet paid", "44 seats, 1 not yet paid",
                                     "Waiting on you", "1 subscriber requested other seats for 2027 Season.", manage_ticket_pass_renewal_board_path(season, show: "requested"),
                                     "Lincoln High&#39;s 44 seats for Our Town", "unless the invoice is paid", manage_ticket_listing_group_path(listings.first, group))
    expect(response.body).to include("Both Nights", "2 shows together", "$30.00")

    get manage_ticket_programs_path(q: "a")
    expect(response.body).to include("Type at least two letters")
    get manage_ticket_programs_path(q: "marcus")
    expect(response.body).to include("Member", "Marcus Okafor", "Patron · through", manage_ticket_membership_path(member.token))
    get manage_ticket_programs_path(q: "dana@")
    expect(response.body).to include("Subscriber", "Dana Whitfield", "2026 Season", "Renewal open")
    get manage_ticket_programs_path(q: "alvarez")
    expect(response.body).to include("Group", "Lincoln High", "Ms. Alvarez · 44 seats for Our Town")
    get manage_ticket_programs_path(q: "nobody-here")
    expect(response.body).to include("Nobody among your subscribers, members, pass holders, or groups matches")

    # "Hold seats for a group" starts on the chosen date's group form.
    get manage_ticket_programs_group_path(listing_id: listings.last.id)
    expect(response).to redirect_to(manage_new_ticket_listing_group_path(listings.last))
    get manage_ticket_programs_group_path(listing_id: 0)
    expect(response).to redirect_to(manage_ticket_programs_path)

    # The pages under it lead back to it.
    get manage_ticket_memberships_path
    expect(response.body).to include(manage_ticket_programs_path)
    get manage_ticket_pass_path(season)
    expect(response.body).to include(manage_ticket_programs_path)

    # Another organization's people are never found.
    other = create(:organization, :pro)
    theirs = other.ticket_membership_levels.create!(name: "Theirs", price_cents: 100)
    other.ticket_memberships.create!(level: theirs, holder_name: "Marcus Elsewhere", status: "active", starts_on: Date.current, ends_on: Date.current + 30)
    get manage_ticket_programs_path(q: "Elsewhere")
    expect(response.body).not_to include("Marcus Elsewhere")
  end
end
