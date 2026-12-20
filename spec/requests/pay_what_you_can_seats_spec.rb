# frozen_string_literal: true

require "rails_helper"

# A Pay what you can date sold by the seat (Tim, 2026-12-19): every seat is
# Pay what you can. A buyer picks seats and chooses the amount at checkout;
# the box office's seat map takes the amount chosen with the buyer, or
# leaves a card's to the buyer's own phone.
RSpec.describe "Pay what you can by the seat", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview-rep", pwyc_enabled: true) } }
  let!(:location) { create(:location, organization: org, name: "The Lodge") }
  let(:production) { create(:production, organization: org, name: "Community Night") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let!(:pwyc) { setup.ticket_tiers.create!(name: "Pay what you can", pricing: "pay_what_you_can", price_cents: 500, position: 0) }
  let!(:show) { create(:show, production: production, location: location, date_and_time: 20.days.from_now.change(hour: 19)) }
  let(:chart) do
    chart = org.seat_charts.create!(location_space: location.default_room, name: "House")
    orchestra = chart.sections.create!(name: "Orchestra", kind: "rows", position: 0)
    orchestra.add_rows!(count: 2, per_row: 6, first_row: "A", first_number: 1)
    chart.relayout!
    chart.update!(status: "active")
    pwyc.zones.create!(seat_section: orchestra)
    setup.update!(seating_mode: "reserved", seat_chart: chart)
    chart
  end
  let(:listing) { chart; ProductionTicketingDates.sync!(setup); TicketListing.find_by!(show: show) }

  def seat(label)
    row, number = label.split
    chart.sections.first.seats.find_by!(row_label: row, number: number)
  end

  it "marks its seats Pay what you can on the map" do
    tiers = Ticketing::Seating.new(listing).payload[:tiers]
    expect(tiers.map { |t| [ t[:name], t[:price_cents], t[:pwyc] ] }).to eq([ [ "Pay what you can", 500, true ] ])
  end

  it "lets a buyer pick seats and choose the amount at checkout" do
    order = TicketCheckout.start!(listing: listing, quantities: { listing.ticket_tiers.first.id.to_s => "2" }, seats: [ seat("B 3").id, seat("B 4").id ])
    expect(PayWhatYouCanCheckout.new(order).state).to eq(:choose)
    TicketCheckout.choose_amount!(order, 1_500)
    expect(order.reload.tickets.map(&:price_cents)).to eq([ 1_500, 1_500 ])
  end

  it "sells seats at the box office at the amount chosen, or leaves a card's to the buyer" do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    listing

    get manage_ticket_listing_seats_path(listing)
    expect(Nokogiri::HTML(response.body).at_css("[data-seat-desk-pwyc]").text.squish).to include("Pay what you can: how much for each ticket?", "$10", "$20", "$30", "Another amount")

    post manage_ticket_listing_seat_sell_path(listing), params: { seat_ids: [ seat("B 3").id, seat("B 4").id ], pay: "cash", pwyc_amount: "20.00", buyer_name: "Dana Whitfield", buyer_email: "dana@example.com" }
    expect([ flash[:notice], flash[:alert] ]).to eq([ "2 seats sold. Collect $40.00 in cash.", nil ])

    post manage_ticket_listing_seat_sell_path(listing), params: { seat_ids: [ seat("B 5").id ], pay: "cash", pwyc_other: "3", buyer_name: "Jo", buyer_email: "jo@example.com" }
    expect(flash[:alert]).to eq("The minimum is $5.00 for each ticket. Issue a comp for less.")

    post manage_ticket_listing_seat_sell_path(listing), params: { seat_ids: [ seat("B 5").id ], pay: "card", buyer_name: "Sam Okafor", buyer_email: "sam@example.com" }
    card = TicketOrder.where(channel: "door_card").last
    expect(PayWhatYouCanCheckout.new(card).state).to eq(:choose)
  end
end
