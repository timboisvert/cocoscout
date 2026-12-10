# frozen_string_literal: true

require "rails_helper"

# Tables that go to one party (Tim, 2026-12-09: all three ways, chosen on
# the chart, with a switch for the empty seats): a group of tables sells
# seat by seat, to one party priced per seat, or whole for one price.
RSpec.describe "Table seating", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let!(:location) { create(:location, organization: org, name: "The Lodge") }
  let(:room) { location.default_room }
  let(:production) { create(:production, organization: org, name: "Boylesque") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let!(:front) { setup.ticket_tiers.create!(name: "Front tables", price_cents: 4_500, position: 0) }
  let!(:booth) { setup.ticket_tiers.create!(name: "Booths", price_cents: 20_000, position: 1) }
  let!(:bar) { setup.ticket_tiers.create!(name: "Bar", price_cents: 2_500, position: 2) }
  let!(:show) { create(:show, production: production, location: location, date_and_time: 20.days.from_now.change(hour: 21)) }
  let!(:chart) do
    chart = org.seat_charts.create!(location_space: room, name: "Cabaret")
    tables = chart.sections.create!(name: "Front tables", kind: "tables", position: 0, table_sale: "party", party_minimum: 2)
    tables.add_rows!(count: 3, per_row: 4, first_row: "T1", first_number: 1)
    booths = chart.sections.create!(name: "Booths", kind: "tables", position: 1, table_sale: "table", table_shape: "long")
    booths.add_rows!(count: 2, per_row: 4, first_row: "T4", first_number: 1)
    stools = chart.sections.create!(name: "Bar", kind: "rows", position: 2)
    stools.add_rows!(count: 1, per_row: 6, first_row: "A", first_number: 1)
    chart.relayout!
    chart.update!(status: "active")
    front.zones.create!(seat_section: tables)
    booth.zones.create!(seat_section: booths)
    bar.zones.create!(seat_section: stools)
    setup.update!(seating_mode: "reserved", seat_chart: chart)
    chart
  end
  let(:tables) { chart.sections.find_by!(name: "Front tables") }
  let(:booths) { chart.sections.find_by!(name: "Booths") }
  let(:listing) { ProductionTicketingDates.sync!(setup); TicketListing.find_by!(show: show) }
  let(:date_front) { listing.ticket_tiers.find_by!(source_tier_id: front.id) }
  let(:date_booth) { listing.ticket_tiers.find_by!(source_tier_id: booth.id) }
  let(:date_bar) { listing.ticket_tiers.find_by!(source_tier_id: bar.id) }

  def at(table, *numbers)
    Seat.joins(:seat_section).where(seat_sections: { seat_chart_id: chart.id }, row_label: table, number: numbers).order(:number).to_a
  end

  def pick(seats)
    post tickets_start_checkout_path(org: profile.slug, event: listing.slug), params: { seat_ids: seats.map(&:id) }
    TicketOrder.order(:id).last
  end

  def seating = Ticketing::Seating.new(listing)

  # Where an order's people sit, without the section's name: "T1 2".
  def seats_of(order) = order.tickets.map { |ticket| ticket.seat.label }

  it "seats one party at a table, closes its empty seats, and holds a table to its fewest people" do
    get tickets_event_path(org: profile.slug, event: listing.slug)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("How many are you?", "Tap a table to take it for your party.", "per seat", "per table", "&quot;table_sale&quot;:&quot;party&quot;", "&quot;table_totals&quot;")

    # A party of three takes Table 1: three tickets at the price per seat.
    order = pick(at("T1", 1, 2, 3))
    expect(response).to redirect_to(tickets_checkout_path(token: order.token))
    expect(seats_of(order)).to contain_exactly("T1 1", "T1 2", "T1 3")
    expect(order.tickets.sum(:price_cents)).to eq(13_500)
    fourth = at("T1", 4).first
    expect(seating.closed?(fourth.id)).to be(true)
    expect(seating.free_seats(date_front).size).to eq(8)
    expect(seating.payload[:sections].first[:seats].find { |s| s[:id] == fourth.id }[:status]).to eq("closed")
    expect(listing.inventory.remaining(tier: date_front)).to eq(8)

    # The fourth seat is not anyone else's, and one person is not a party.
    pick([ fourth ])
    expect(flash[:alert]).to include("Table 1 was just taken")
    pick(at("T2", 1))
    expect(flash[:alert]).to include("Table 2 is for parties of 2 to 4")

    # Asked for by number: the best open table, together.
    post tickets_start_checkout_path(org: profile.slug, event: listing.slug), params: { quantities: { date_front.id.to_s => "2" } }
    by_number = TicketOrder.order(:id).last
    expect(seats_of(by_number)).to contain_exactly("T2 1", "T2 2")
    post tickets_start_checkout_path(org: profile.slug, event: listing.slug), params: { quantities: { date_front.id.to_s => "5" } }
    expect(flash[:alert]).to include("fits a party of 5")

    # The first party's hold runs out: its table opens again by itself.
    order.update!(status: "expired", expires_at: 1.minute.ago)
    expect(seating.closed?(fourth.id)).to be(false)
    expect(seating.tables.open?(seating.tables.table_of(fourth.id))).to be(true)
  end

  it "opens the empty seats again when the switch is on and every other table is taken" do
    pick(at("T1", 1, 2, 3))
    pick(at("T2", 1, 2))
    pick(at("T3", 1, 2))
    expect(seating.free_seats(date_front)).to be_empty

    tables.update!(reopen_empty_seats: true)
    expect(seating.free_seats(date_front).map(&:label)).to contain_exactly("T1 4", "T2 3", "T2 4", "T3 3", "T3 4")
    late = pick(at("T1", 4))
    expect(response).to redirect_to(tickets_checkout_path(token: late.token))
    expect(late.tickets.sole).to have_attributes(seat_label: "Front tables, Table 1", price_cents: 4_500)
  end

  it "sells a whole table for one price, whatever the party's size, online and at the box office" do
    order = pick(at("T4", 1, 2, 3))
    expect(order.tickets.count).to eq(3)
    expect(order.tickets.pluck(:price_cents)).to contain_exactly(6_667, 6_667, 6_666)
    expect(seating.closed?(at("T4", 4).first.id)).to be(true)

    # A cash sale by number at the box office: one party, one booth, one price.
    listing.show.update!(date_and_time: 1.hour.from_now)
    cash = TicketDoor.new(listing.reload, owner).sell({ date_booth.id.to_s => "2" }, kind: "cash", buyer_name: "Marchetti")
    expect(seats_of(cash)).to contain_exactly("T5 1", "T5 2")
    expect(cash.tickets.sum(:price_cents)).to eq(20_000)

    # Bar seats in the same room still sell seat by seat.
    stools = pick(at("A", 3))
    expect(stools.tickets.sole).to have_attributes(seat_label: "Bar A 3", price_cents: 2_500)
  end

  it "leads a date's seat map with its tables, and names a party's table at the door" do
    party = pick(at("T1", 1, 2, 3))
    party.update!(buyer_name: "Dana Okafor", buyer_email: "okafor@example.com")
    TicketOrderSettlement.settle!(party, payment_intent_id: "pi_1")
    expect(party.tickets.first.seat_label).to eq("Front tables, Table 1")
    hold = listing.seat_holds.create!(organization: org, name: "Headliner's guests", kind: "house", created_by: owner)
    at("T2", 1, 2, 3, 4).each { |seat| hold.hold_seats.create!(ticket_listing: listing, seat_id: seat.id) }

    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    get manage_ticket_listing_seats_path(listing)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("By table", "Dana Okafor", "party of 3", "Not here yet", "1 empty seat closed", "Headliner&#39;s guests", "Open · seats 4",
                                     "of 5 reserved", "1 table held by name and 1 empty seat closed at parties&#39; tables", "seat-desk#pickTable", "Closed at a party&#39;s table")

    # Someone joins the party at its whole-price booth: the booth is already paid for.
    booth_party = pick(at("T4", 1, 2))
    booth_party.update!(buyer_name: "Sam Reyes", buyer_email: "reyes@example.com")
    TicketOrderSettlement.settle!(booth_party, payment_intent_id: "pi_2")
    post manage_ticket_listing_seat_sell_path(listing), params: { seat_ids: at("T4", 3).map(&:id), pay: "cash", buyer_name: "Sam Reyes", buyer_email: "reyes@example.com" }
    expect(flash[:notice]).to include("1 seat sold")
    joined = TicketOrder.order(:id).last
    expect(joined.tickets.sole).to have_attributes(price_cents: 0, seat_label: "Booths, Table 4")

    # The door's list says where to walk a party.
    listing.show.update!(date_and_time: 1.hour.from_now)
    get door_path(listing)
    expect(response.body).to include("3 Front tables · Table 1")
  end

  it "chooses how a group of tables sells on the chart" do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    json = { "Accept" => "application/json" }
    get manage_seat_chart_path(chart)
    expect(response.body).to include("How these tables sell", "To one party, priced per seat", "The whole table for one price", "Seat by seat. Parties may share a table.",
                                     "Fewest people at a table", "table again when every other table is taken.")

    # New tables go to one party, two people or more.
    post manage_sections_seat_chart_path(chart), params: { seat_section: { kind: "tables" } }, headers: json, as: :json
    added = chart.sections.reload.order(:id).last
    expect(added).to have_attributes(kind: "tables", table_sale: "party", party_minimum: 2, reopen_empty_seats: false)

    patch manage_section_seat_chart_path(chart, added), params: { seat_section: { table_sale: "table" } }, headers: json, as: :json
    patch manage_section_seat_chart_path(chart, added), params: { seat_section: { reopen_empty_seats: "1" } }, headers: json, as: :json
    patch manage_section_seat_chart_path(chart, added), params: { seat_section: { party_minimum: "9" } }, headers: json, as: :json
    expect(added.reload).to have_attributes(table_sale: "table", reopen_empty_seats: true, party_minimum: 4)
    expect(response.parsed_body.to_json).to include("\"table_sale\":\"table\"")
  end
end
