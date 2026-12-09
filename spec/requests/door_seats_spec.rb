# frozen_string_literal: true

require "rails_helper"

# Working the door on a date sold by seat (the redrawn 1.5, page 22): whoever
# sells picks the seats, best available or on the map, and the sale names
# them; and the page listens for a handheld scanner, which types a ticket's
# code like a keyboard.
RSpec.describe "Working the door: seats and a handheld scanner", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let!(:location) { create(:location, organization: org, name: "The Lodge") }
  let(:room) { location.default_room }
  let(:production) { create(:production, organization: org, name: "Boylesque") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let!(:premium) { setup.ticket_tiers.create!(name: "Premium", price_cents: 4_000, position: 0) }
  let!(:show) { create(:show, production: production, location: location, date_and_time: 2.hours.from_now) }
  let(:orchestra) do
    chart = org.seat_charts.create!(location_space: room, name: "Concert layout")
    section = chart.sections.create!(name: "Orchestra", kind: "rows", position: 0)
    section.add_rows!(count: 2, per_row: 6, first_row: "A", first_number: 1)
    chart.relayout!
    chart.update!(status: "active")
    section.seats.find_by!(row_label: "A", number: 1).update!(kind: "wheelchair")
    premium.zones.create!(seat_section: section)
    setup.update!(seating_mode: "reserved", seat_chart: chart)
    section
  end
  let(:listing) { orchestra; ProductionTicketingDates.sync!(setup); TicketListing.find_by!(show: show) }
  let(:date_premium) { listing.ticket_tiers.find_by!(source_tier_id: premium.id) }

  def seat(label)
    row, number = label.split
    orchestra.seats.find_by!(row_label: row, number: number)
  end

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "offers Best available and the map in Sell, and sells the seats picked, by name" do
    get door_path(listing)
    expect(response).to have_http_status(:ok)
    block = Nokogiri::HTML(response.body).at_css("[data-door-seats]")
    expect(block.text.squish).to include("Best available", "On the map", "How many?", "Where?", "Premium $40.00", "Show me others", "Accessible seating", "Theirs")
    expect(block["data-action"]).to eq("seat-map:change->door-sell#seats")
    expect(block["data-seat-map-mode-value"]).to eq("buy")
    expect(response.body).to include("data-tier-id=\"#{date_premium.id}\"")

    # Cash for two picked seats: the seats say how many, whatever the rows held.
    post door_sell_path(listing), params: { seat_ids: [ seat("B 3").id, seat("B 4").id ], quantities: { date_premium.id.to_s => "0" }, kind: "cash" }
    expect(flash[:notice]).to eq("Sold 2 at the door — collect $80.00 cash. Seats: B 3 and B 4.")
    order = listing.ticket_orders.order(:id).last
    expect(order.tickets.map { |t| t.seat.label }).to contain_exactly("B 3", "B 4")
    expect(order.tickets.pluck(:status).uniq).to eq(%w[checked_in])

    # A seat somebody already has is refused in plain words, and nothing is sold.
    expect {
      post door_sell_path(listing), params: { seat_ids: [ seat("B 3").id ], kind: "cash" }
    }.not_to change(Ticket, :count)
    expect(flash[:alert]).to be_present

    # A wheelchair space waits for someone who needs it until "Accessible seating" is chosen.
    post door_sell_path(listing), params: { seat_ids: [ seat("A 1").id ], kind: "card" }
    expect(flash[:alert]).to include("kept for people who need accessible seating")
    post door_sell_path(listing), params: { seat_ids: [ seat("A 1").id ], accessible: "1", kind: "card" }
    held = listing.ticket_orders.order(:id).last
    expect(response).to redirect_to(door_card_path(listing, token: held.token))
    expect(held.tickets.map { |t| t.seat.label }).to eq([ "A 1" ])

    # With no seats picked, a count still seats them in the best seats left, and says where.
    post door_sell_path(listing), params: { quantities: { date_premium.id.to_s => "1" }, kind: "comp" }
    expect(flash[:notice]).to match(/\AComped 1 and checked them in\. Seat: [AB] \d+\.\z/)
  end

  it "listens for a handheld scanner on the page, counts who is here, and checks in the code it types" do
    order = TicketCheckout.start!(listing: listing, quantities: { date_premium.id.to_s => "2" })
    order.update!(buyer_name: "Dana Scully", buyer_email: "dana@example.com")
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_scan")
    get door_path(listing)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-door-target='here']").text).to eq("0 of 2 here")
    expect(page.at_css("[data-door-target='scanPanel']").text.squish).to include("Ready for a handheld scanner", "Last scans", "A handheld scanner needs no set-up here")
    expect(page.at_css("form[data-action='submit->door#typedCode'] input[data-door-target='codeInput']")).to be_present

    # What the scanner types is the ticket's code, or the whole address a ticket's QR code holds.
    ticket = order.tickets.order(:id).first
    post door_check_in_path(listing), params: { code: "https://cocoscout.com/v/#{ticket.code}" }, as: :json
    body = response.parsed_body
    expect(body).to include("kind" => "admitted", "holder" => "Dana Scully")
    expect(body["seat"]).to match(/\A[AB] \d+\z/)
    expect(body["counts"]).to include("checked_in" => 1)
  end
end
