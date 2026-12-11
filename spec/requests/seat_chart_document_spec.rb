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

    get manage_seat_chart_path(chart)
    expect(response.body).to include("Open the designer", manage_design_seat_chart_path(chart))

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
