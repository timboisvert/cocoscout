# frozen_string_literal: true

require "rails_helper"

# The seat chart's workspace (Tim, 2026-12-08: "a room you arrange, not a
# form you fill in"): sections and labels dragged into place, a section's
# numbers changed one field at a time, seats marked, and the order Best
# available offers the sections in. The workspace's script sends JSON and
# is answered with the whole chart.
RSpec.describe "The seat chart workspace", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let!(:location) { create(:location, organization: org, name: "The Lodge") }
  let(:room) { location.default_room }
  let(:chart) { org.seat_charts.create!(location_space: room, name: "Cabaret") }
  let(:json) { { "ACCEPT" => "application/json" } }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def sent(method, path, params = {})
    send(method, path, params: params, headers: json, as: :json)
    response.parsed_body
  end

  def section_named(body, name) = body["chart"]["sections"].find { |s| s["name"] == name }

  it "starts with a stage, and adds tables, rows, and a standing area under one another" do
    get manage_seat_chart_path(chart)
    expect(response.body).to include("data-seat-chart-editor-payload-value", "Rows of seats", "A standing area", "In this room",
                                     "Best seats are offered in this order, top first.", "See it as a buyer", "Make it active", "Nothing in this room yet")
    expect(chart.labels.pluck(:kind, :text)).to eq([ [ "stage", "Stage" ] ])

    body = sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "tables" })
    expect(response).to have_http_status(:ok)
    tables = section_named(body, "Tables")
    expect(body["section_id"]).to eq(tables["id"])
    expect(tables).to include("kind" => "tables", "rows" => 6, "per_row" => 4, "tables_per_row" => 3, "first_row" => "T1", "table_shape" => "round", "count" => 24)
    expect(tables["tables"].size).to eq(6)
    expect(tables["tables"].first).to include("label" => "T1", "shape" => "round")
    # Two rows of three tables: the fourth table sits under the first.
    first, fourth = tables["tables"].values_at(0, 3)
    expect(fourth["cx"]).to eq(first["cx"])
    expect(fourth["cy"]).to be > first["cy"]
    # Under the stage.
    expect(tables["y"]).to be > body["chart"]["labels"].first["y"]

    body = sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "rows" })
    rows = section_named(body, "Seats")
    expect(rows).to include("rows" => 5, "per_row" => 10, "first_row" => "A", "first_number" => 1, "count" => 50)
    expect(rows["y"]).to be >= tables["y"] + tables["height"]

    body = sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "standing" })
    standing = section_named(body, "Standing room")
    expect(standing).to include("standing_capacity" => 30, "count" => 30)
    expect(standing["y"]).to be >= rows["y"] + rows["height"]
    expect(body["chart"]["summary"]).to eq("24 seats at 6 tables · 50 seats in rows · standing room for 30")

    # A second of a kind gets a name of its own.
    body = sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "tables" })
    expect(body["chart"]["sections"].map { |s| s["name"] }).to eq([ "Tables", "Seats", "Standing room", "Tables 2" ])
  end

  it "moves a section, with its seats, to where it is dropped and leaves the others where they are" do
    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "rows" })
    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "tables" })
    seats, tables = chart.sections.reload.to_a
    seat = seats.seats.first
    before = [ seat.x - seats.x, seat.y - seats.y ]
    tables_at = [ tables.x, tables.y ]

    body = sent(:patch, manage_section_seat_chart_path(chart, seats), seat_section: { x: 40, y: 400 })
    expect(section_named(body, "Seats")).to include("x" => 40, "y" => 400)
    expect([ seat.reload.x - 40, seat.y - 400 ]).to eq(before)
    expect(tables.reload).to have_attributes(x: tables_at.first, y: tables_at.last)
    # The picture grows to hold it.
    expect(body["chart"]["height"]).to be >= 400 + seats.reload.height

    # A later change to its numbers keeps it where it was dropped.
    body = sent(:patch, manage_section_seat_chart_path(chart, seats), seat_section: { per_row: 12 })
    expect(section_named(body, "Seats")).to include("x" => 40, "y" => 400, "per_row" => 12, "count" => 60)
  end

  it "changes a section one field at a time: its name, its size, its numbering, and a table's shape" do
    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "rows" })
    section = chart.sections.reload.first

    body = sent(:patch, manage_section_seat_chart_path(chart, section), seat_section: { name: "Orchestra" })
    expect(section_named(body, "Orchestra")).to include("rows" => 5, "per_row" => 10)

    body = sent(:patch, manage_section_seat_chart_path(chart, section), seat_section: { rows: 3 })
    expect(section_named(body, "Orchestra")).to include("rows" => 3, "per_row" => 10, "count" => 30)
    expect(section.seats.reload.map(&:row_label).uniq).to eq(%w[A B C])

    body = sent(:patch, manage_section_seat_chart_path(chart, section), seat_section: { per_row: 8 })
    expect(section_named(body, "Orchestra")).to include("rows" => 3, "per_row" => 8, "count" => 24)

    a1 = section.seats.reload.find_by!(row_label: "A", number: 1)
    body = sent(:patch, manage_section_seat_chart_path(chart, section), seat_section: { first_row: "k" })
    expect(section_named(body, "Orchestra")).to include("first_row" => "K", "first_number" => 1)
    expect(a1.reload).to have_attributes(row_label: "K", number: 1, label: "K 1")
    body = sent(:patch, manage_section_seat_chart_path(chart, section), seat_section: { first_number: 101 })
    expect(a1.reload).to have_attributes(row_label: "K", number: 101, label: "K 101")
    expect(section.seats.reload.map(&:row_label).uniq).to eq(%w[K L M])
    expect(section_named(body, "Orchestra")).to include("first_number" => 101, "count" => 24)

    # A name it cannot have is said, and nothing changes.
    body = sent(:patch, manage_section_seat_chart_path(chart, section), seat_section: { name: "" })
    expect(response).to have_http_status(:unprocessable_content)
    expect(body["error"]).to include("Name")
    expect(section.reload.name).to eq("Orchestra")

    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "tables" })
    tables = chart.sections.reload.last
    round = tables.seats.first.then { |s| [ s.x, s.y ] }
    body = sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { table_shape: "long" })
    expect(section_named(body, "Tables")).to include("table_shape" => "long")
    expect(section_named(body, "Tables")["tables"].first).to include("shape" => "long")
    expect(tables.seats.reload.first.then { |s| [ s.x, s.y ] }).not_to eq(round)
    body = sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { tables_per_row: 6 })
    tops = section_named(body, "Tables")["tables"]
    expect(tops.map { |t| t["cy"] }.uniq.size).to eq(1)
    body = sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { rows: 8, per_row: 6 })
    expect(section_named(body, "Tables")).to include("rows" => 8, "per_row" => 6, "count" => 48)
    expect(tables.seats.reload.map(&:row_label).uniq).to eq(%w[T1 T2 T3 T4 T5 T6 T7 T8])
    # No two seats share a place.
    expect(Seat.where(seat_section_id: chart.sections.select(:id)).pluck(:x, :y).uniq.size).to eq(chart.seats.count)
  end

  it "puts a table's seats on the sides that are chosen" do
    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "tables" })
    tables = chart.sections.reload.last
    top_of = ->(body) { section_named(body, "Tables")["tables"].first }
    seats_of = -> { tables.seats.reload.select { |s| s.row_label == "T1" } }

    # A round table's seats go all the way around until sides are chosen.
    get manage_seat_chart_path(chart)
    expect(response.body).to include("Seats on")
    body = sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { rows: 2, per_row: 4 })
    expect(section_named(body, "Tables")).to include("table_sides" => %w[top right bottom left])
    top = top_of.(body)
    expect(seats_of.call.map { |s| s.y <=> top["cy"] }).to eq([ -1, 0, 1, 0 ])

    # Only the bottom: every seat is below the table's middle, facing up the room.
    body = sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { table_sides: "bottom" })
    expect(section_named(body, "Tables")).to include("table_sides" => %w[bottom])
    expect(tables.reload.table_sides).to eq("bottom")
    top = top_of.(body)
    expect(seats_of.call).to all(satisfy { |s| s.y > top["cy"] })

    # Two sides that do not touch share the seats.
    body = sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { table_sides: "left right" })
    top = top_of.(body)
    expect(seats_of.call.map { |s| s.x <=> top["cx"] }.tally).to eq(1 => 2, -1 => 2)

    # A long table with seats only on its left and right stands upright; with
    # an end chosen as well as its long sides, the end has one seat.
    body = sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { table_shape: "long" })
    top = top_of.(body)
    expect(top["height"]).to be > top["width"]
    body = sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { table_sides: "top bottom left", per_row: 5 })
    top = top_of.(body)
    expect(top["width"]).to be > top["height"]
    ends = seats_of.call.select { |s| s.y == top["cy"] }
    expect(ends.size).to eq(1)
    expect(ends.first.x).to be < top["cx"] - top["width"] / 2

    # The shape's usual sides store nothing, and no side at all is the usual again.
    sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { table_sides: "top bottom" })
    expect(tables.reload.table_sides).to be_nil
    body = sent(:patch, manage_section_seat_chart_path(chart, tables), seat_section: { table_sides: "" })
    expect(section_named(body, "Tables")).to include("table_sides" => %w[top bottom])
    expect(Seat.where(seat_section_id: tables.id).pluck(:x, :y).uniq.size).to eq(tables.seats.count)
  end

  it "adds, moves, renames, and removes labels" do
    body = sent(:post, manage_labels_seat_chart_path(chart), kind: "bar")
    bar = body["chart"]["labels"].find { |l| l["kind"] == "bar" }
    expect(body["label_id"]).to eq(bar["id"])
    expect(bar).to include("text" => "Bar")

    body = sent(:patch, manage_label_seat_chart_path(chart, bar["id"]), x: 700, y: 300)
    expect(body["chart"]["labels"].find { |l| l["id"] == bar["id"] }).to include("x" => 700, "y" => 300)
    body = sent(:patch, manage_label_seat_chart_path(chart, bar["id"]), text: "The long bar")
    expect(body["chart"]["labels"].find { |l| l["id"] == bar["id"] }).to include("text" => "The long bar", "x" => 700)

    body = sent(:delete, manage_label_seat_chart_path(chart, bar["id"]))
    expect(body["chart"]["labels"].map { |l| l["kind"] }).to eq([ "stage" ])

    # Another organization's label is not found.
    other = create(:organization, :pro)
    theirs = other.seat_charts.create!(location_space: create(:location, organization: other).default_room, name: "Theirs")
    patch manage_label_seat_chart_path(chart, theirs.labels.first), params: { text: "Mine" }, headers: json, as: :json
    expect(response).to have_http_status(:not_found)
    expect(theirs.labels.first.text).to eq("Stage")
  end

  it "marks picked seats, and checks the chart against the room's own numbers" do
    room.update!(capacity: 40, wheelchair_spaces: 1)
    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "rows" })
    section = chart.sections.reload.first
    a1, a2, a3 = section.seats.where(row_label: "A").order(:number).first(3)

    body = sent(:patch, manage_seats_seat_chart_path(chart), seat_ids: [ a1.id ], kind: "wheelchair")
    expect(a1.reload.kind).to eq("wheelchair")
    expect(body["chart"]["checks"]).to eq([
      [ false, "The room allows 40 people and this chart holds 50, 10 more than the room allows." ],
      [ true, "The room has 1 wheelchair space and so does the chart." ]
    ])

    body = sent(:patch, manage_seats_seat_chart_path(chart), seat_ids: [ a2.id, a3.id ], killed: "1")
    expect([ a2.reload.killed, a3.reload.killed ]).to eq([ true, true ])
    expect(section_named(body, "Seats")).to include("count" => 48)
    sent(:patch, manage_seats_seat_chart_path(chart), seat_ids: [ a3.id ], killed: "0")
    expect(a3.reload.killed).to be(false)
    sent(:patch, manage_seats_seat_chart_path(chart), seat_ids: [ a3.id ], note: "Behind a pillar")
    expect(a3.reload.note).to eq("Behind a pillar")

    # A room with no numbers of its own is not mentioned.
    room.update!(capacity: nil, wheelchair_spaces: nil)
    expect(Ticketing::ChartPayload.for(chart.reload)[:checks]).to eq([])
  end

  it "offers the best seats in the order the sections are listed, top first" do
    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "rows", name: "Balcony" })
    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "rows", name: "Orchestra" })
    balcony, orchestra = chart.sections.reload.to_a
    expect(chart.seats.min_by(&:best_rank).seat_section).to eq(balcony)

    body = sent(:post, manage_order_seat_chart_path(chart), ids: [ orchestra.id, balcony.id ])
    expect(body["chart"]["sections"].map { |s| s["name"] }).to eq(%w[Orchestra Balcony])
    seats = Seat.where(seat_section_id: [ balcony.id, orchestra.id ])
    expect(seats.min_by(&:best_rank).seat_section).to eq(orchestra)
    expect(seats.where(seat_section_id: orchestra.id).maximum(:best_rank)).to be < seats.where(seat_section_id: balcony.id).minimum(:best_rank)
    # The order is not where they sit: neither moved.
    expect(orchestra.reload.y).to be > balcony.reload.y
  end

  it "keeps a seat that was on a ticket, and its numbers" do
    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "rows" })
    section = chart.sections.reload.first
    e10 = section.seats.find_by!(row_label: "E", number: 10)
    allow_any_instance_of(SeatSection).to receive(:on_tickets?).and_return(true)
    allow(Ticket).to receive(:where).and_call_original
    allow(Ticket).to receive(:where).with(seat_id: array_including(e10.id)).and_return(double(distinct: double(pluck: [ e10.id ])))

    body = sent(:patch, manage_section_seat_chart_path(chart, section), seat_section: { first_row: "K" })
    expect(response).to have_http_status(:unprocessable_content)
    expect(body["error"]).to eq("Seats has tickets on its seats, so their numbers stay as they are.")
    expect(section_named(body, "Seats")).to include("first_row" => "A", "locked" => true)

    sent(:patch, manage_section_seat_chart_path(chart, section), seat_section: { rows: 4 })
    expect(e10.reload.killed).to be(true)
    expect(section.seats.reload.where(row_label: "E").pluck(:number)).to eq([ 10 ])

    body = sent(:delete, manage_section_seat_chart_path(chart, section))
    expect(response).to have_http_status(:unprocessable_content)
    expect(body["error"]).to include("has tickets on its seats")
    expect(SeatSection.exists?(section.id)).to be(true)
  end

  it "renames the chart, and removes a section nothing was sold from" do
    sent(:post, manage_sections_seat_chart_path(chart), seat_section: { kind: "rows" })
    body = sent(:patch, manage_seat_chart_path(chart), seat_chart: { name: "Cabaret, full house" })
    expect(body["chart"]["name"]).to eq("Cabaret, full house")
    body = sent(:patch, manage_seat_chart_path(chart), seat_chart: { name: " " })
    expect(response).to have_http_status(:unprocessable_content)
    expect(chart.reload.name).to eq("Cabaret, full house")

    body = sent(:delete, manage_section_seat_chart_path(chart, chart.sections.first))
    expect(body["chart"]["sections"]).to eq([])
    expect(body["chart"]["summary"]).to eq("Nothing in this room yet")
  end

  it "is closed to another organization's manager" do
    other_owner = create(:user, password: password)
    other = create(:organization, :pro, owner: other_owner)
    create(:organization_role, :manager, user: other_owner, organization: other)
    theirs = other.seat_charts.create!(location_space: create(:location, organization: other).default_room, name: "Theirs")
    post manage_sections_seat_chart_path(theirs), params: { seat_section: { kind: "rows" } }, headers: json, as: :json
    expect(response).to have_http_status(:not_found)
    expect(theirs.sections.count).to eq(0)
  end
end

# Prices painted onto the room (Tim, 2026-12-08): a ticket type's zone can be
# some rows of a section, a seat has one owner, a lower price owns no seats,
# and a full house is every seat at its owner's price.
RSpec.describe "Zones and prices painted onto a chart", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview") } }
  let!(:location) { create(:location, organization: org, name: "The Playhouse") }
  let(:room) { location.default_room }
  let(:production) { create(:production, organization: org, name: "The Winter's Tale") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let!(:premium) { setup.ticket_tiers.create!(name: "Premium", price_cents: 5_800, position: 0) }
  let!(:standard) { setup.ticket_tiers.create!(name: "Standard", price_cents: 4_200, position: 1) }
  let!(:student) { setup.ticket_tiers.create!(name: "Student", price_cents: 3_200, position: 2) }
  let!(:show) { create(:show, production: production, location: location, date_and_time: 20.days.from_now.change(hour: 19)) }
  let(:listing) { ProductionTicketingDates.sync!(setup); TicketListing.find_by!(show: show) }
  let!(:chart) do
    org.seat_charts.create!(location_space: room, name: "Full house", status: "active").tap do |c|
      orchestra = c.sections.create!(name: "Orchestra", kind: "rows", position: 1)
      orchestra.add_rows!(count: 4, per_row: 6, first_row: "A", first_number: 1)
      c.sections.create!(name: "Floor", kind: "standing", standing_capacity: 10, position: 2).layout!
    end
  end
  let(:orchestra) { chart.sections.first }
  let(:floor) { chart.sections.second }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def paint!(map, choice: chart.id)
    patch manage_update_production_ticketing_path(production, section: "seating"),
          params: { production_ticketing: { own_seating: "1", seating_choice: choice }, zone_map: map.to_json }
    expect(response).to redirect_to(manage_edit_production_ticketing_path(production, section: "seating"))
    [ premium, standard, student ].each(&:reload)
  end

  it "saves each type's rows, gives a seat one owner, and prices a full house" do
    paint!({ owners: { premium.id => { orchestra.id => %w[A B] }, standard.id => { orchestra.id => %w[B C D], floor.id => "all" } },
             good_in: { student.id => [ standard.id ] } })
    # One choice sets the way of selling from the chart itself.
    expect(setup.reload).to have_attributes(seat_chart_id: chart.id, seating_mode: "mixed")
    expect(premium.zones.sole).to have_attributes(seat_section_id: orchestra.id, row_labels: %w[A B])
    # Row B was Premium's first, so Standard gets C and D only.
    expect(standard.zones.find_by!(seat_section_id: orchestra.id).row_labels).to eq(%w[C D])
    expect(standard.zones.find_by!(seat_section_id: floor.id).row_labels).to eq([])
    expect(student.zones).to be_empty
    expect(student).to have_attributes(good_in_tier_ids: [ standard.id ], lower_price?: true)

    a1 = orchestra.seats.find_by!(row_label: "A", number: 1)
    c1 = orchestra.seats.find_by!(row_label: "C", number: 1)
    expect([ premium.sells_seat?(a1), premium.sells_seat?(c1) ]).to eq([ true, false ])
    expect([ standard.sells_seat?(c1), student.sells_seat?(c1), student.sells_seat?(a1) ]).to eq([ true, true, false ])
    tiers = [ premium, standard, student ]
    expect(Ticketing::ZoneMap.owner(tiers, c1)).to eq(standard)
    expect(Ticketing::ZoneMap.owner([ student, standard ], c1)).to eq(standard)
    # 12 Premium seats, 12 Standard seats, and 10 standing at Standard.
    expect(Ticketing::ZoneMap.full_house_cents(tiers, chart)).to eq(12 * 5_800 + 22 * 4_200)
    expect(Ticketing::ZoneMap.words(premium)).to eq("Orchestra, rows A and B")
    expect(Ticketing::ZoneMap.words(standard)).to eq("Orchestra, rows C and D and Floor")
    expect(Ticketing::ZoneMap.words(student)).to eq("A lower price, good in Standard")
    expect(Ticketing::ZoneMap.read(tiers)).to eq(
      "owners" => { premium.id.to_s => { orchestra.id.to_s => %w[A B] }, standard.id.to_s => { orchestra.id.to_s => %w[C D], floor.id.to_s => "all" } },
      "good_in" => { student.id.to_s => [ standard.id ] }
    )

    get manage_edit_production_ticketing_path(production, section: "seating")
    expect(response.body).to include("Zones and prices", "A full house at these prices is", "$1,620.00", "A lower price that owns no seats", "Every date sells")
    expect(response.body).not_to include("How seats sell")

    # A section painted in every row is kept whole, so a new row sells too.
    paint!({ owners: { premium.id => { orchestra.id => %w[A B C D] } }, good_in: {} })
    expect(premium.zones.sole.row_labels).to eq([])
    expect(student.reload).to have_attributes(good_in_tier_ids: [], lower_price?: false)
    orchestra.add_rows!(count: 1, per_row: 6, first_row: "E", first_number: 1)
    expect(premium.reload.sells_seat?(orchestra.seats.find_by!(row_label: "E", number: 1))).to be(true)
  end

  it "sells each date by its rows: counts, best available, the map, and a picked seat's type" do
    paint!({ owners: { premium.id => { orchestra.id => %w[A] }, standard.id => { orchestra.id => %w[B C D], floor.id => "all" } }, good_in: { student.id => [ standard.id ] } })
    date_premium = listing.ticket_tiers.find_by!(source_tier_id: premium.id)
    date_standard = listing.ticket_tiers.find_by!(source_tier_id: standard.id)
    date_student = listing.ticket_tiers.find_by!(source_tier_id: student.id)
    expect(date_student.lower_price?).to be(true)
    inventory = listing.inventory
    expect(inventory.remaining(tier: date_premium)).to eq(6)
    expect(inventory.remaining(tier: date_standard)).to eq(28)
    expect(inventory.remaining(tier: date_student)).to eq(28)
    expect(Ticketing::BestAvailable.pick(listing, date_premium, 2).seats.map(&:row_label).uniq).to eq(%w[A])
    expect(Ticketing::BestAvailable.pick(listing, date_standard, 2).seats.map(&:row_label).uniq).to eq(%w[B])

    payload = Ticketing::Seating.new(listing).payload
    seats = payload[:sections].first[:seats]
    expect(seats.find { |s| s[:label] == "A 1" }[:tier_id]).to eq(date_premium.id)
    expect(seats.find { |s| s[:label] == "C 1" }[:tier_id]).to eq(date_standard.id)
    # A section with two owners names neither; the standing area names its own.
    expect(payload[:sections].first[:tier_id]).to be_nil
    expect(payload[:sections].second[:tier_id]).to eq(date_standard.id)
    expect(payload[:tiers].map { |t| t.slice(:name, :lower_price) }).to eq([ { name: "Premium", lower_price: false }, { name: "Standard", lower_price: false }, { name: "Student", lower_price: true } ])
    expect(payload[:tiers].map { |t| t[:color] }.uniq.size).to eq(3)

    # A seat outside a type's rows is refused for it.
    b1 = orchestra.seats.find_by!(row_label: "B", number: 1)
    expect { Ticketing::Inventory.reserve!(listing, { date_premium => 1 }, seats: { date_premium => [ b1.id ] }) { } }.to raise_error(Ticketing::Inventory::SoldOut)
    expect { Ticketing::Inventory.reserve!(listing, { date_standard => 1 }, seats: { date_standard => [ b1.id ] }) { } }.not_to raise_error
  end

  it "keeps a date's rows when it takes its own prices, and lets that date be painted for itself" do
    paint!({ owners: { premium.id => { orchestra.id => %w[A] }, standard.id => { orchestra.id => %w[B C D], floor.id => "all" } }, good_in: { student.id => [ standard.id ] } })
    date_premium = listing.ticket_tiers.find_by!(source_tier_id: premium.id)
    date_standard = listing.ticket_tiers.find_by!(source_tier_id: standard.id)
    date_student = listing.ticket_tiers.find_by!(source_tier_id: student.id)
    get manage_edit_ticket_listing_path(listing, section: "seating")
    expect(response.body).to include("Give this date its own prices to paint them for this date alone.")
    expect(response.body).not_to include("data-zone-painter-map-value")

    patch manage_ticket_listing_path(listing), params: { section: "tickets", ticket_listing: { own_prices: "1" } }
    expect(listing.reload.inherits_tiers).to be(false)
    [ date_premium, date_standard, date_student ].each(&:reload)
    expect(date_premium.source_tier_id).to be_nil
    expect(date_premium.zones.sole).to have_attributes(seat_section_id: orchestra.id, row_labels: %w[A])
    expect(date_standard.zones.map { |z| [ z.seat_section_id, z.row_labels ] }).to contain_exactly([ orchestra.id, %w[B C D] ], [ floor.id, [] ])
    expect(date_student).to have_attributes(good_in_tier_ids: [ date_standard.id ], lower_price?: true)
    expect(listing.inventory.remaining(tier: date_premium)).to eq(6)
    expect(listing.inventory.remaining(tier: date_student)).to eq(28)

    # The date's own map: Premium takes row B for this date only.
    get manage_edit_ticket_listing_path(listing, section: "seating")
    expect(response.body).to include("data-zone-painter-map-value", "Zones and prices")
    patch manage_ticket_listing_path(listing), params: { section: "seating", ticket_listing: { own_seating: "0" },
      zone_map: { owners: { date_premium.id => { orchestra.id => %w[A B] }, date_standard.id => { orchestra.id => %w[C D], floor.id => "all" } }, good_in: { date_student.id => [ date_standard.id ] } }.to_json }
    expect(date_premium.reload.zones.sole.row_labels).to eq(%w[A B])
    expect(listing.reload.inventory.remaining(tier: date_premium)).to eq(12)
    # The production's own are as they were.
    expect(premium.reload.zones.sole.row_labels).to eq(%w[A])
  end

  it "goes back to general admission with the one choice, and an unreadable map changes nothing" do
    paint!({ owners: { premium.id => { orchestra.id => "all" } }, good_in: {} })
    patch manage_update_production_ticketing_path(production, section: "seating"), params: { production_ticketing: { own_seating: "1", seating_choice: chart.id }, zone_map: "not json" }
    expect(premium.reload.zones.count).to eq(1)

    paint!({ owners: {}, good_in: {} }, choice: "general")
    expect(setup.reload).to have_attributes(seat_chart_id: nil, seating_mode: "general")
    expect(setup.charts_in_play).to eq([])
  end
end
