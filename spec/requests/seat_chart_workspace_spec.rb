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
