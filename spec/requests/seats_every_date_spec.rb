# frozen_string_literal: true

require "rails_helper"

# The rest of the redrawn Seating section (Tim, 2026-12-08): seats held on
# every date of a production, and a ticket set that remembers the rows its
# types cover on a chart.
RSpec.describe "Seats held on every date, and prices saved with a chart", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview") } }
  let!(:location) { create(:location, organization: org, name: "The Playhouse") }
  let(:room) { location.default_room }
  let!(:chart) do
    chart = org.seat_charts.create!(location_space: room, name: "Playhouse, full house", status: "active")
    orchestra = chart.sections.create!(name: "Orchestra", kind: "rows", position: 0)
    orchestra.add_rows!(count: 4, per_row: 12, first_row: "A", first_number: 1)
    orchestra.seats.find_by!(row_label: "D", number: 1).update!(kind: "wheelchair")
    orchestra.seats.find_by!(row_label: "D", number: 2).update!(kind: "companion")
    chart
  end
  let(:orchestra) { chart.sections.first }
  let(:production) { create(:production, organization: org, name: "The Winter's Tale") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true, seating_mode: "reserved", seat_chart: chart) }
  let!(:premium) { setup.ticket_tiers.create!(name: "Premium", price_cents: 5_800, position: 0) }
  let!(:standard) { setup.ticket_tiers.create!(name: "Standard", price_cents: 4_200, position: 1) }
  let!(:student) { setup.ticket_tiers.create!(name: "Student", price_cents: 3_200, position: 2) }
  let!(:show) { create(:show, production: production, location: location, date_and_time: 20.days.from_now.change(hour: 19, min: 30)) }
  let!(:later_show) { create(:show, production: production, location: location, date_and_time: 21.days.from_now.change(hour: 19, min: 30)) }
  let(:listing) { TicketListing.find_by!(show: show) }
  let(:later) { TicketListing.find_by!(show: later_show) }

  def seat(label)
    row, number = label.split
    orchestra.seats.find_by!(row_label: row, number: number)
  end

  before do
    Ticketing::ZoneMap.save!([ premium, standard, student ], [ chart ],
                             "owners" => { premium.id.to_s => { orchestra.id.to_s => %w[A B] }, standard.id.to_s => { orchestra.id.to_s => %w[C D] } },
                             "good_in" => { student.id.to_s => [ standard.id ] })
    ProductionTicketingDates.sync!(setup)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  it "holds seats on every coming date, lets them go before each show, and keeps a date's own let-go" do
    # One seat is already sold on the first date: it is left alone there.
    order = TicketCheckout.start!(listing: listing, quantities: { listing.ticket_tiers.find_by!(source_tier_id: standard.id).id.to_s => "1" }, seats: [ seat("D 8").id ])
    TicketOrderSettlement.settle!(order.tap { |o| o.update!(buyer_name: "Avery", buyer_email: "avery@example.com") }, payment_intent_id: "pi_1")

    get manage_edit_production_ticketing_path(production, section: "seating")
    expect(response.body).to include("Held on every date", "Hold seats", "No other seats are held on every date.", "Wheelchair spaces and companion seats",
                                     "let go to everyone when the rest of their zone sells out")

    ids = %w[8 9 10 11].map { |n| seat("D #{n}").id }
    post manage_production_ticketing_seat_holds_path(production), params: { seat_ids: ids, seat_hold: { kind: "house", name: "", release_hours_before: "2" } }
    expect(response).to redirect_to(manage_edit_production_ticketing_path(production, section: "seating"))
    expect(flash[:notice]).to eq("House seats: 4 seats held on every date.")
    hold = setup.standing_holds.reload.sole
    expect(hold).to have_attributes(name: "House seats", kind: "house", release_hours_before: 2, seat_chart: chart)
    expect(hold.seat_words).to eq("Orchestra, D 8 to D 11")
    expect(hold.release_words).to eq("Let go 2 hours before the show")

    first = listing.seat_holds.sole
    expect(first).to have_attributes(name: "House seats", owner: hold, release_at: show.date_and_time - 2.hours)
    expect(first.hold_seats.map(&:seat_id)).to match_array(ids - [ seat("D 8").id ])
    expect(later.seat_holds.sole.hold_seats.count).to eq(4)
    expect(Ticketing::Seating.new(later).taken?(seat("D 9").id)).to be(true)

    get manage_edit_production_ticketing_path(production, section: "seating")
    expect(response.body).to include("Orchestra, D 8 to D 11", "Let go 2 hours before the show", "Let go on every date")
    get manage_ticket_listing_seats_path(listing)
    expect(response.body).to include("House seats", "let go at 5:30 PM")

    # Let go by hand on one date: it stays let go there when holds are placed again.
    delete manage_ticket_listing_seat_hold_path(later, later.seat_holds.sole)
    Ticketing::StandingHolds.apply!(setup)
    expect(later.seat_holds.live.count).to eq(0)

    # A date added later is held too.
    third = create(:show, production: production, location: location, date_and_time: 22.days.from_now.change(hour: 19, min: 30))
    ProductionTicketingDates.sync!(setup.reload)
    expect(TicketListing.find_by!(show: third).seat_holds.sole.hold_seats.count).to eq(4)

    # Changing when they are let go changes the dates still holding.
    patch manage_production_ticketing_seat_hold_path(production, hold), params: { seat_hold: { kind: "house", name: "Press seats", release_hours_before: "" } }
    expect(flash[:notice]).to include("Press seats")
    expect(first.reload).to have_attributes(name: "Press seats", release_at: nil)

    # A seat nobody picked, or a seat of another chart, is refused.
    post manage_production_ticketing_seat_holds_path(production), params: { seat_ids: [], seat_hold: { kind: "house" } }
    expect(flash[:alert]).to include("Pick the seats to hold")

    delete manage_production_ticketing_seat_hold_path(production, hold)
    expect(flash[:notice]).to eq("Press seats let go on every date.")
    expect(setup.standing_holds.reload.count).to eq(0)
    expect(listing.seat_holds.live.count).to eq(0)
    expect(Ticketing::Seating.new(listing).taken?(seat("D 9").id)).to be(false)
  end

  it "saves a production's painted rows with its ticket set and paints the next production that starts from it" do
    post manage_ticket_sets_path, params: { from_production_id: production.id, back: "production", name: "Playhouse, standard prices", for_room: "1" }
    set = org.ticket_sets.sole
    expect(set.seat_chart).to eq(chart)
    expect(set.painted?).to be(true)
    # The rows are kept by the set's own ticket types.
    premium_type, standard_type, student_type = set.types.to_a
    expect(set.zone_map).to eq("owners" => { premium_type.id.to_s => { orchestra.id.to_s => %w[A B] }, standard_type.id.to_s => { orchestra.id.to_s => %w[C D] } },
                               "good_in" => { student_type.id.to_s => [ standard_type.id ] })
    expect(set.named_map).to eq("owners" => { "Premium" => { orchestra.id.to_s => %w[A B] }, "Standard" => { orchestra.id.to_s => %w[C D] } },
                                "good_in" => { "Student" => [ "Standard" ] })
    # The chart's first set with rows is its default ticket set.
    expect(chart.reload.default_ticket_set).to eq(set)
    get manage_ticketing_settings_section_path(section: "sets")
    expect(response.body).to include("Seats on Playhouse, full house", "The default ticket set", "A full house on Playhouse, full house is")
    copy = set.copy!("Copy")
    expect(copy.named_map).to eq(set.named_map)
    expect(chart.reload.default_ticket_set).to eq(set)
    copy.destroy!

    # The next production in the room starts from the set: its types come
    # painted, with nothing to do on its Seating section.
    spring = create(:production, organization: org, name: "Spring Show")
    create(:show, production: spring, location: location, date_and_time: 40.days.from_now.change(hour: 19))
    RoomTicketingSetting.find_or_initialize_by(location_space: room).tap { |s| s.organization = org }.update!(seating_mode: "reserved", default_seat_chart_id: chart.id)
    patch manage_update_production_ticketing_path(spring, section: "tickets"), params: { production_ticketing: { ticket_set_id: set.id, ticket_tiers_attributes: {
      "0" => { name: "Premium", price: "58", position: 0 }, "1" => { name: "Standard", price: "42", position: 1 }, "2" => { name: "Student", price: "32", position: 2 }
    } } }
    spring_setup = spring.reload.production_ticketing
    expect(spring_setup.ticket_set).to eq(set)
    # Its dates go on sale: they sell on the room's chart, and the set paints it.
    spring_setup.update!(enabled: true)
    ProductionTicketingDates.sync!(spring_setup)
    tiers = spring_setup.ticket_tiers.index_by(&:name)
    expect(Ticketing::ZoneMap.words(tiers["Premium"])).to include("rows A to B").or include("rows A and B")
    expect(tiers["Standard"].zone_cover.transform_values(&:to_a)).to eq(orchestra.id => %w[C D])
    expect(tiers["Student"].good_in_tier_ids).to eq([ tiers["Standard"].id ])
    spring_listing = spring.ticket_listings.sole
    expect(spring_listing.inventory.remaining(tier: spring_listing.ticket_tiers.find_by!(source_tier_id: tiers["Premium"].id))).to eq(24)

    # Painting again by hand is never overwritten by the set.
    expect(set.paint!(spring_setup)).to be(false)
  end
end
