# frozen_string_literal: true

require "rails_helper"

# The designer's save (seat charts plan, Part 1): the browser keeps the
# whole chart as one document and sends it back; the server checks it and
# stores it. The rules that protect tickets are the server's.
RSpec.describe "Saving a seat chart from the designer", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let!(:location) { create(:location, organization: org, name: "The Lodge") }
  let(:room) { location.default_room }
  let!(:chart) do
    chart = org.seat_charts.create!(location_space: room, name: "Cabaret")
    chart.sections.create!(name: "Orchestra", kind: "rows", position: 1).add_rows!(count: 2, per_row: 3, first_row: "A")
    chart.sections.create!(name: "Tables", kind: "tables", position: 2).add_rows!(count: 2, per_row: 4, first_row: "T1")
    chart
  end
  let(:orchestra) { chart.sections.find_by!(name: "Orchestra") }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def document = Ticketing::ChartDocument.for(chart.reload).deep_stringify_keys.then { |doc| JSON.parse(doc.to_json) }

  def save(doc)
    put manage_document_seat_chart_path(chart), params: { document: doc }.to_json, headers: { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" }
    response.parsed_body
  end

  def part(doc, name) = doc["sections"].find { |section| section["name"] == name }

  def ticket_on(seat)
    production = create(:production, organization: org)
    setup = ProductionTicketing.create!(production: production, organization: org, enabled: true, seating_mode: "reserved", seat_chart: chart)
    tier = setup.ticket_tiers.create!(name: "General", price_cents: 2_000, position: 0)
    show = create(:show, production: production, location: location, date_and_time: 20.days.from_now)
    ProductionTicketingDates.sync!(setup)
    listing = TicketListing.find_by!(show: show)
    order = create(:ticket_order, ticket_listing: listing, organization: org, status: "paid")
    create(:ticket, ticket_order: order, ticket_listing: listing, ticket_tier: listing.ticket_tiers.first, seat: seat, seat_section: seat.seat_section, status: "valid")
    tier
  end

  it "shows the designer with the whole chart, and a chart sent back unchanged moves nothing" do
    get manage_design_seat_chart_path(chart)
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    root = page.at_css("[data-controller='seat-designer']")
    sent = JSON.parse(root["data-seat-designer-document-value"])
    expect(sent["sections"].map { |section| [ section["name"], section["seats"].size, section["tables"].size ] }).to eq([ [ "Orchestra", 6, 0 ], [ "Tables", 8, 2 ] ])
    expect(root["data-seat-designer-url-value"]).to eq(manage_document_seat_chart_path(chart))
    # No sidebar and no page header: the chart is the page.
    expect(page.at_css("nav, aside")).to be_nil
    expect(page.css("[data-designer-do]").map { |button| button["data-designer-do"] }).to include("undo", "redo", "zoom-in", "zoom-out", "fit", "grid", "preview", "add", "edit", "copy", "remove", "rename")
    expect(page.css("[data-add-kind]").map { |card| card["value"] }).to eq(%w[rows tables standing stage other])
    expect(page.at_css("[data-designer='name']").text).to eq("Cabaret")
    expect(page.at_css("header input")).to be_nil
    expect(response.body).not_to include("turbo_confirm", "data-turbo-confirm")

    before = Seat.order(:id).pluck(:id, :row_label, :number, :x, :y, :best_rank)
    body = save(document)
    expect(response).to have_http_status(:ok)
    expect(Seat.order(:id).pluck(:id, :row_label, :number, :x, :y, :best_rank)).to eq(before)
    expect(body["document"]["lock_version"]).to eq(chart.reload.lock_version)
    expect(chart.designed_at).to be_present
  end

  it "moves a section with its seats, adds a section the browser made, and removes one" do
    doc = document
    rows = part(doc, "Orchestra")
    rows["x"] += 45
    rows["seats"].each { |seat| seat["x"] += 45 }
    doc["sections"].delete(part(doc, "Tables"))
    doc["sections"] << { "key" => SecureRandom.uuid, "name" => "Standing room", "kind" => "standing", "x" => 300, "y" => 400, "width" => 260, "height" => 90, "standing_capacity" => 40 }
    doc["sections"] << { "key" => SecureRandom.uuid, "name" => "Balcony", "kind" => "rows", "x" => 100, "y" => 600, "width" => 156, "height" => 48, "best_order" => "front",
                         "seats" => [ { "key" => SecureRandom.uuid, "row" => "A", "number" => 1, "x" => 141.5, "y" => 630 }, { "key" => SecureRandom.uuid, "row" => "A", "number" => 2, "x" => 171.5, "y" => 630 } ] }
    was = orchestra.seats.order(:id).pluck(:id, :x)

    save(doc)
    expect(response).to have_http_status(:ok)
    expect(orchestra.reload.seats.order(:id).pluck(:id, :x)).to eq(was.map { |id, x| [ id, x + 45 ] })
    expect(chart.reload.sections.pluck(:name, :kind, :position)).to eq([ [ "Orchestra", "rows", 1 ], [ "Standing room", "standing", 2 ], [ "Balcony", "rows", 3 ] ])
    balcony = chart.sections.find_by!(name: "Balcony")
    expect(balcony.seats.pluck(:label, :x, :best_rank)).to eq([ [ "A 1", 141.5, 300_000 ], [ "A 2", 171.5, 300_001 ] ])
    expect(SeatTable.count).to eq(0)
  end

  it "refuses a save made from a chart that has changed since, and one for another organization's chart" do
    doc = document
    save(doc)
    expect(response).to have_http_status(:ok)
    body = save(doc)
    expect(response).to have_http_status(:conflict)
    expect(body).to include("stale" => true)

    other = create(:organization, :pro)
    theirs = other.seat_charts.create!(location_space: create(:location, organization: other).default_room, name: "Theirs")
    put manage_document_seat_chart_path(theirs), params: { document: Ticketing::ChartDocument.for(theirs) }.to_json, headers: { "CONTENT_TYPE" => "application/json", "ACCEPT" => "application/json" }
    expect(response).to have_http_status(:not_found)
  end

  it "keeps a sold seat: left out, it is marked not for sale; renumbered, the save is refused; its section can't be removed" do
    seat = orchestra.seats.find_by!(label: "A 2")
    ticket_on(seat)

    doc = document
    expect(part(doc, "Orchestra")).to include("locked" => true)
    part(doc, "Orchestra")["seats"].reject! { |s| s["row"] == "A" }
    save(doc)
    expect(response).to have_http_status(:ok)
    expect(orchestra.reload.seats.where(row_label: "A").pluck(:label, :killed)).to eq([ [ "A 2", true ] ])

    doc = document
    part(doc, "Orchestra")["seats"].find { |s| s["row"] == "A" }["number"] = 9
    body = save(doc)
    expect(response).to have_http_status(:unprocessable_content)
    expect(body["error"]).to eq("Orchestra A 2 is on a ticket, so it keeps its row and number.")
    expect(body["document"]["lock_version"]).to eq(chart.reload.lock_version)

    doc = document
    doc["sections"].delete(part(doc, "Orchestra"))
    body = save(doc)
    expect(response).to have_http_status(:unprocessable_content)
    expect(body["error"]).to eq("Orchestra has tickets sold, so it can't be removed.")
    expect(chart.reload.sections.pluck(:name)).to include("Orchestra")
  end

  it "takes the prices painted on a row along when the row is renamed, and lets two rows trade names" do
    production = create(:production, organization: org)
    setup = ProductionTicketing.create!(production: production, organization: org, enabled: true, seating_mode: "reserved", seat_chart: chart)
    premium = setup.ticket_tiers.create!(name: "Premium", price_cents: 4_000, position: 0)
    zone = premium.zones.create!(seat_section: orchestra, row_labels: [ "A" ])
    set = org.ticket_sets.create!(name: "Cabaret prices", location_space: room, seat_chart: chart, zone_map: { "owners" => { "Premium" => { orchestra.id.to_s => [ "A" ] } }, "good_in" => {} })
    a1 = orchestra.seats.find_by!(label: "A 1")

    doc = document
    part(doc, "Orchestra")["seats"].each { |seat| seat["row"] = { "A" => "B", "B" => "A" }.fetch(seat["row"]) }
    save(doc)
    expect(response).to have_http_status(:ok)
    expect(a1.reload.label).to eq("B 1")
    expect(zone.reload.row_labels).to eq([ "B" ])
    expect(set.reload.zone_map["owners"]["Premium"][orchestra.id.to_s]).to eq([ "B" ])
  end

  # ---- What only the designer can draw (plan steps 6 and 7) ----

  it "keeps a turned section, tables of every shape each turned its own way, and chairs placed by hand" do
    doc = document
    orchestra_part = part(doc, "Orchestra")
    orchestra_part["rotation"] = 90
    tables = part(doc, "Tables")
    tables["arrangement"] = { "profile" => { "kind" => "tables", "arrangement" => "arc" }, "free" => true }
    tables["tables"][0].merge!("shape" => "half", "rotation" => 400, "sides" => [ "bottom" ], "hand" => true)
    tables["tables"][1].merge!("shape" => "booth", "rotation" => 22.5, "sides" => %w[top left right sideways])
    tables["seats"][0].merge!("x" => tables["seats"][0]["x"] + 7.25, "hand" => true)

    answer = save(doc)
    expect(response).to have_http_status(:ok), answer["error"].to_s
    expect(orchestra.reload.rotation).to eq(90)
    section = chart.sections.find_by!(name: "Tables")
    expect(section.tables.order(:label).pluck(:label, :shape, :rotation, :sides, :hand)).to eq([ [ "T1", "half", 40.0, "bottom", true ], [ "T2", "booth", 22.5, "top right left", false ] ])
    expect(section.seats.find_by!(key: tables["seats"][0]["key"])).to have_attributes(x: tables["seats"][0]["x"], hand: true)
    expect(section.free?).to be(true)
    expect(orchestra.free?).to be(true)

    # Every map is told: the section is turned, and each top its shape, its turn, and its sides.
    payload = Ticketing::ChartPayload.for(chart.reload)
    expect(payload[:sections].map { |one| [ one[:name], one[:rotation], one[:free] ] }).to eq([ [ "Orchestra", 90.0, true ], [ "Tables", 0.0, true ] ])
    expect(payload[:sections].last[:tables].map { |top| top.values_at(:label, :shape, :rotation, :sides) }).to eq([ [ "T1", "half", 40.0, [ "bottom" ] ], [ "T2", "booth", 22.5, %w[top right left] ] ])
    expect(answer["document"]["sections"].first["rotation"]).to eq(90.0)
  end

  it "measures a chart by the room a turned section takes" do
    tall = org.seat_charts.create!(location_space: room, name: "Long room")
    section = tall.sections.create!(name: "Side", kind: "rows", position: 1)
    section.add_rows!(count: 2, per_row: 30, first_row: "A")
    wide, high = tall.width, tall.height

    section.update!(rotation: 90)
    tall.reload
    # On its side, the block is as tall as it was wide.
    expect(tall.height).to be > high + 300
    expect(tall.height).to be_within(60).of(section.y + section.height / 2 + section.width / 2 + SeatChart::MARGIN)
    expect(wide).to be >= SeatChart::WIDTH
  end

  it "offers the front row first when rows are named from the back" do
    doc = document
    rows = part(doc, "Orchestra")
    # Row B is now the front row: the names run from the back of the house.
    rows["seats"].each { |seat| seat["row"] = { "A" => "B", "B" => "A" }.fetch(seat["row"]) }
    rows["numbering"] = { "front" => %w[B A] }
    answer = save(doc)
    expect(response).to have_http_status(:ok), answer["error"].to_s

    orchestra.reload
    expect(orchestra.numbering).to eq("front" => %w[B A])
    expect(orchestra.rows_from_front.map(&:first)).to eq(%w[B A])
    best = orchestra.seats.reorder(:best_rank).first(3).map(&:row_label).uniq
    expect(best).to eq([ "B" ])
    expect(answer["document"]["sections"].first["numbering"]).to eq("front" => %w[B A])

    # A list that is not row names is not kept.
    doc = document
    part(doc, "Orchestra")["numbering"] = { "front" => [ "B", "not a row!" ] }
    save(doc)
    expect(orchestra.reload.numbering).to eq({})
  end

  # ---- What the chart's first page used to do, now the designer's ----

  it "marks seats, and checks the chart against the room's own numbers" do
    room.update!(capacity: 12, wheelchair_spaces: 1)
    doc = document
    a1, a2, a3 = part(doc, "Orchestra")["seats"].select { |seat| seat["row"] == "A" }.sort_by { |seat| seat["number"] }
    a1["kind"] = "wheelchair"
    a2["killed"] = true
    a3["note"] = "  Behind a   pillar "
    answer = save(doc)
    expect(response).to have_http_status(:ok), answer["error"].to_s

    seats = orchestra.reload.seats.where(row_label: "A").order(:number)
    expect(seats.map { |seat| [ seat.kind, seat.killed, seat.note ] }).to eq([ [ "wheelchair", false, nil ], [ "standard", true, nil ], [ "standard", false, "Behind a pillar" ] ])
    # 14 seats were drawn; one is not for sale.
    expect(answer["document"]["checks"]).to eq([
      { "fine" => false, "words" => "The room allows 12 people and this chart holds 13, 1 more than the room allows." },
      { "fine" => true, "words" => "The room has 1 wheelchair space and so does the chart." }
    ])

    # A kind that is not one is a standard seat.
    doc = document
    part(doc, "Orchestra")["seats"].first["kind"] = "throne"
    save(doc)
    expect(orchestra.reload.seats.where(kind: "throne")).to be_empty
  end

  it "offers the best seats in the order the sections are sent, and moves nothing for it" do
    expect(chart.seats.min_by(&:best_rank).seat_section.name).to eq("Orchestra")
    places = chart.seats.to_h { |seat| [ seat.id, [ seat.x, seat.y ] ] }

    doc = document
    doc["sections"].reverse!
    answer = save(doc)
    expect(response).to have_http_status(:ok), answer["error"].to_s
    expect(chart.reload.sections.map(&:name)).to eq(%w[Tables Orchestra])
    tables = chart.sections.find_by!(name: "Tables")
    expect(chart.seats.min_by(&:best_rank).seat_section).to eq(tables)
    expect(tables.seats.maximum(:best_rank)).to be < orchestra.reload.seats.minimum(:best_rank)
    expect(chart.seats.reload.to_h { |seat| [ seat.id, [ seat.x, seat.y ] ] }).to eq(places)
  end

  it "keeps how a group of tables sells" do
    doc = document
    part(doc, "Tables").merge!("table_sale" => "party", "party_minimum" => 2, "reopen_empty_seats" => true)
    save(doc)
    tables = chart.sections.find_by!(name: "Tables")
    expect(tables).to have_attributes(table_sale: "party", party_minimum: 2, reopen_empty_seats: true)
    expect(tables.party_tables?).to be(true)

    doc = document
    part(doc, "Tables").merge!("table_sale" => "table", "party_minimum" => nil, "reopen_empty_seats" => false)
    save(doc)
    expect(tables.reload).to have_attributes(table_sale: "table", party_minimum: nil, reopen_empty_seats: false)

    # A way that is not one changes nothing, and a party is never asked to
    # be larger than the table (four seats here).
    doc = document
    part(doc, "Tables").merge!("table_sale" => "auction", "party_minimum" => 9)
    save(doc)
    expect(tables.reload).to have_attributes(table_sale: "table", party_minimum: 4)
  end

  it "keeps a stage's shape and size, more kinds of shapes, and what a block of rows was set out around" do
    doc = document
    stage = doc["labels"].first
    stage.merge!("shape" => "rounded", "width" => 255, "height" => 195, "rotation" => 90)
    doc["labels"] << { "key" => SecureRandom.uuid, "kind" => "pillar", "text" => "Pillar", "x" => 600, "y" => 300, "width" => 30, "height" => 30, "rotation" => 0, "shape" => "circle" }
    doc["labels"] << { "key" => SecureRandom.uuid, "kind" => "dance_floor", "text" => "Dance floor", "x" => 700, "y" => 300, "width" => 240, "height" => 180, "rotation" => 0, "shape" => "star" }
    part(doc, "Orchestra")["arrangement"] = { "free" => true, "profile" => { "kind" => "rows", "shape" => "around", "around" => stage["key"], "reach" => "sides" } }
    answer = save(doc)
    expect(response).to have_http_status(:ok), answer["error"].to_s

    labels = chart.reload.labels.index_by(&:kind)
    expect(labels["stage"]).to have_attributes(shape: "rounded", width: 255, height: 195, rotation: 90)
    expect(labels["pillar"]).to have_attributes(shape: "circle", text: "Pillar")
    # A shape that is not one is a plain box.
    expect(labels["dance_floor"].shape).to be_nil
    expect(orchestra.reload.arrangement["profile"]).to include("shape" => "around", "around" => stage["key"], "reach" => "sides")
    expect(Ticketing::ChartPayload.for(chart)[:labels].map { |label| label[:kind] }).to include("stage", "pillar", "dance_floor")

    # A kind that is not one is refused, and nothing is saved.
    doc = document
    doc["labels"] << { "key" => SecureRandom.uuid, "kind" => "moat", "text" => "Moat", "x" => 0, "y" => 0, "width" => 30, "height" => 30 }
    save(doc)
    expect(response).to have_http_status(:unprocessable_content)
    expect(chart.reload.labels.count).to eq(3)

    # The designer offers every kind and every shape.
    get manage_design_seat_chart_path(chart)
    page = Nokogiri::HTML(response.body)
    expect(page.css("#add-other-kind option").map { |option| option["value"] }).to eq(SeatChartLabel::KINDS - [ "stage" ])
    expect(page.css("#add-stage-shape option").map { |option| option["value"] }).to eq([ "", *SeatChartLabel::SHAPES ])
    expect(page.at_css("[data-designer-do='around']")).to be_present
  end

  it "refuses two seats with one name, and a chart that did not arrive whole" do
    doc = document
    part(doc, "Orchestra")["seats"].first(2).each { |seat| seat["number"] = 7 }
    body = save(doc)
    expect(response).to have_http_status(:unprocessable_content)
    expect(body["error"]).to eq("Orchestra has two seats named A 7.")

    doc = document
    part(doc, "Orchestra").delete("seats")
    save(doc)
    expect(response).to have_http_status(:unprocessable_content)
    expect(orchestra.reload.seats.count).to eq(6)
  end
end
