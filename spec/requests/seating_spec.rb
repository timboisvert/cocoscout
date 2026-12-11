# frozen_string_literal: true

require "rails_helper"

# Seating (advanced ticketing plan §1, V1.4 step 4a): a chart drawn for a
# room, zones on it for the production's ticket types, the inventory that
# counts seats, best available, and the box office's seat map with holds.
RSpec.describe "Seating", type: :request do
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
  let!(:general) { setup.ticket_tiers.create!(name: "General", price_cents: 2_500, position: 1) }
  let!(:show) { create(:show, production: production, location: location, date_and_time: 20.days.from_now.change(hour: 19)) }
  let(:listing) { ProductionTicketingDates.sync!(setup); TicketListing.find_by!(show: show) }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def draw_chart
    post manage_seat_charts_path, params: { seat_chart: { location_space_id: room.id, name: "Concert layout" } }
    chart = SeatChart.last
    # What the designer saves, set down here by the model.
    chart.sections.create!(name: "Orchestra", kind: "rows", position: 1).add_rows!(count: 3, per_row: 6, first_row: "A", first_number: 1)
    chart.sections.create!(name: "Balcony", kind: "rows", position: 2).add_rows!(count: 2, per_row: 4, first_row: "AA", first_number: 101)
    chart.sections.create!(name: "Floor", kind: "standing", standing_capacity: 40, position: 3).layout!
    chart.relayout!
    chart.reload
  end

  def zone!(chart)
    orchestra, balcony, floor = chart.sections.to_a
    patch manage_update_production_ticketing_path(production, section: "seating"),
          params: { production_ticketing: { seating_choice: chart.id },
                    zone_map: { owners: { premium.id => { orchestra.id => "all" }, general.id => { balcony.id => "all", floor.id => "all" } }, good_in: {} }.to_json }
    [ orchestra, balcony, floor ]
  end

  it "draws a chart for a room from Rooms and seating, with seats marked, and the room can choose it at once" do
    get manage_ticketing_settings_path(section: "rooms")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-room-charts='#{room.id}']").text.squish).to include("The Lodge has no seat chart yet.", "New chart")
    expect(page.at_css("#new-chart-room-#{room.id} form")["action"]).to eq(manage_seat_charts_path)
    # Seats can't be chosen for a room with no chart.
    expect(page.at_css("#room_#{room.id}_seating_choice_seats")["disabled"]).to be_present
    get manage_new_seat_chart_path(room_id: room.id)
    # A location's only room goes by the location's name (Tim, 2026-11-18).
    expect(response.body).to include("New chart for The Lodge")
    expect(response.body).not_to include("Main room")

    chart = draw_chart
    expect(chart).to have_attributes(status: "active", seat_count: 26, standing_capacity: 40, kind: "mixed")
    orchestra = chart.sections.first
    expect(orchestra.rows.map(&:first)).to eq(%w[A B C])
    expect(orchestra.seats.pluck(:label)).to include("A 1", "C 6")
    expect(chart.sections.second.seats.pluck(:label)).to include("AA 101", "AB 104")
    # Laid out: the balcony sits below the orchestra, every seat has a place.
    expect(chart.sections.second.y).to be > orchestra.y
    expect(orchestra.seats.pluck(:x).uniq.size).to eq(6)
    # Best rank: the middle of the front row first.
    expect(orchestra.seats.min_by(&:best_rank).row_label).to eq("A")

    get manage_seat_chart_path(chart)
    expect(response).to redirect_to(manage_design_seat_chart_path(chart))
    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Concert layout", "Orchestra", "Balcony", "Floor", "data-seat-designer-document-value", "wheelchair space")

    a1, a2 = orchestra.seats.where(row_label: "A").order(:number).first(2)
    a1.update!(kind: "wheelchair")
    a2.update!(killed: true)
    expect(a1.reload).to have_attributes(kind: "wheelchair", accessible?: true)
    expect(a2.reload.killed).to be(true)
    expect(chart.seat_count).to eq(25)

    # The room's first chart is its default chart, and the room still sells by count.
    expect(RoomTicketingSetting.for(room)).to have_attributes(seating_mode: "general", default_seat_chart_id: chart.id)
    get manage_ticketing_settings_path(section: "rooms")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-chart-row='#{chart.id}']").text.squish).to include("Concert layout", "The default chart", "25 seats · standing room for 40")
    expect(page.at_css("#room_#{room.id}_seating_choice_general")["checked"]).to be_present
    expect(response.body).to include("Seats on the default chart", "Concert layout: 25 seats · standing room for 40. Buyers pick")
    # One choice: a chart says by itself that it is seats and standing.
    patch manage_ticketing_settings_room_path(room), params: { room_ticketing_setting: { seating_choice: "seats" } }
    expect(flash[:notice]).to eq("Saved. The Lodge sells seats on Concert layout.")
    expect(RoomTicketingSetting.for(room)).to have_attributes(seating_mode: "mixed", default_seat_chart_id: chart.id)
    patch manage_ticketing_settings_room_path(room), params: { room_ticketing_setting: { seating_choice: "general" } }
    expect(flash[:notice]).to eq("Saved. The Lodge sells general admission.")
    expect(RoomTicketingSetting.for(room)).to have_attributes(seating_mode: "general", default_seat_chart_id: chart.id)
  end

  it "lists a new chart on Rooms and seating at once, and a production's pages lead to the designer and back" do
    # The room's card has never been saved, and the chart is still listed (Tim, 2026-12-10).
    listing
    post manage_seat_charts_path, params: { seat_chart: { location_space_id: room.id, name: "Cabaret layout" } }
    chart = SeatChart.find_by!(name: "Cabaret layout")
    get manage_ticketing_settings_path(section: "rooms")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-chart-row='#{chart.id}']").text.squish).to include("Cabaret layout", "The default chart")
    # Nothing is drawn on it yet, so the room can't sell seats on it yet.
    expect(page.at_css("#room_#{room.id}_seating_choice_seats")["disabled"]).to be_present

    # The chart is only the room: nothing in its designer chooses where it
    # sells or lists productions (Tim, 2026-12-10: "This is incredibly confusing").
    get manage_design_seat_chart_path(chart)
    expect(response.body).not_to include("Sell the room on this chart", "Set prices", "Make it active")
    chart.sections.create!(name: "Floor", kind: "rows", position: 1).add_rows!(count: 2, per_row: 4, first_row: "A")

    # The room is set to sell on the chart on Rooms and seating.
    patch manage_ticketing_settings_room_path(room), params: { room_ticketing_setting: { seating_choice: "seats" } }
    expect(RoomTicketingSetting.for(room)).to have_attributes(seating_mode: "reserved", default_seat_chart_id: chart.id)
    get manage_ticketing_settings_path(section: "rooms")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("#room_#{room.id}_seating_choice_seats")["checked"]).to be_present
    expect(page.at_css("[data-chart-row='#{chart.id}']").text.squish).to include("The Lodge sells seats on this chart")
    expect(page.at_css("[data-chart-prices]")).to be_nil

    # The production's own pages lead to the chart and back.
    get manage_edit_production_ticketing_path(production, section: "seating")
    expect(Nokogiri::HTML(response.body).at_css("[data-settings-card='seating'] a[href='#{manage_design_seat_chart_path(chart, production_id: production.id)}']").text.squish).to eq("Design")
    get manage_design_seat_chart_path(chart, production_id: production.id)
    expect(response.body).to include(ERB::Util.html_escape("#{production.name}: seating"))
    get manage_edit_production_ticketing_path(production, section: "tickets")
    pointer = Nokogiri::HTML(response.body).at_css("[data-seating-pointer]")
    expect(pointer.text.squish).to include("Dates sell by the seat on Cabaret layout.")
    expect(pointer.at_css("a")["href"]).to eq(manage_edit_production_ticketing_path(production, section: "seating"))
  end

  it "sells by the seat once the production picks the chart and zones, and counts seats, holds and standing room" do
    chart = draw_chart
    orchestra, balcony, floor = zone!(chart)
    # The chart is the room's default chart, so the production keeps no chart of its own.
    expect(setup.reload).to have_attributes(seating_mode: "mixed", seat_chart_id: nil)
    expect(setup.chosen_chart).to eq(chart)
    expect(premium.reload.zone_section_ids).to eq([ orchestra.id ])
    expect(general.reload.zone_section_ids).to contain_exactly(balcony.id, floor.id)
    get manage_edit_production_ticketing_path(production, section: "seating")
    expect(response.body).to include("Prices on Concert layout", "data-zone-painter-map-value", "A full house at these prices is", "$1,920.00")

    expect(listing.seated?).to be(true)
    expect(listing.effective_seating_mode).to eq("mixed")
    # The date's copies of the types follow the production's zones.
    date_premium = listing.ticket_tiers.find_by!(source_tier_id: premium.id)
    date_general = listing.ticket_tiers.find_by!(source_tier_id: general.id)
    expect(date_premium.zone_section_ids).to eq([ orchestra.id ])

    inventory = listing.inventory
    expect(inventory.capacity).to eq(66)
    expect(inventory.remaining).to eq(66)
    expect(inventory.remaining(tier: date_premium)).to eq(18)
    expect(inventory.remaining(tier: date_general)).to eq(48)

    # Hold four orchestra seats from the seat map.
    get manage_ticket_listing_path(listing)
    expect(response.body).to include("Seat map")
    get manage_ticket_listing_seats_path(listing)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Hold these seats", "Concert layout", "Premium", "No seats are held. Every open seat is for sale.")
    a_row = orchestra.seats.where(row_label: "A").order(:number).to_a
    post manage_ticket_listing_seat_holds_path(listing), params: { seat_ids: a_row.first(4).map(&:id), kind: "house", name: "Press night" }
    hold = listing.seat_holds.last
    expect(hold).to have_attributes(name: "Press night", kind: "house")
    expect(hold.hold_seats.count).to eq(4)
    expect(listing.inventory.remaining(tier: date_premium)).to eq(14)
    expect(listing.inventory.fits?({ date_premium => 15 })).to be(false)
    expect(listing.inventory.fits?({ date_premium => 14, date_general => 48 })).to be(true)

    # The same seat can't be held twice.
    post manage_ticket_listing_seat_holds_path(listing), params: { seat_ids: [ a_row.first.id ], kind: "manual" }
    expect(flash[:alert]).to include("already sold or held")

    get manage_ticket_listing_seats_path(listing, format: :json)
    payload = response.parsed_body
    held = payload["sections"].first["seats"].select { |s| s["status"] == "held" }
    expect(held.size).to eq(4)
    expect(held.first["hold"]["name"]).to eq("Press night")
    expect(payload["sections"].first["tier_name"]).to eq("Premium")
    expect(payload["sections"].last["standing_remaining"]).to eq(40)

    # Best available: a block together in the best row that has room.
    pick = Ticketing::BestAvailable.pick(listing, date_premium, 2)
    expect(pick.together).to be(true)
    expect(pick.seats.map(&:label)).to eq([ "A 5", "A 6" ])
    expect(pick.seats.map(&:row_label).uniq).to eq([ "A" ])
    three = Ticketing::BestAvailable.pick(listing, date_premium, 3)
    expect(three.together).to be(true)
    expect(three.seats.map(&:row_label).uniq).to eq([ "B" ])
    expect(three.seats.map(&:number)).to eq([ 2, 3, 4 ])
    expect(Ticketing::BestAvailable.pick(listing, date_premium, 15)).to be_nil

    # Reserving named seats under the lock; a held seat is refused.
    b_row = orchestra.seats.where(row_label: "B").order(:number).to_a
    expect {
      Ticketing::Inventory.reserve!(listing, { date_premium => 1 }, seats: { date_premium => [ a_row.first.id ] }) { }
    }.to raise_error(Ticketing::Inventory::SoldOut)
    expect {
      Ticketing::Inventory.reserve!(listing, { date_premium => 1 }, seats: { date_premium => [ b_row.first.id ] }) { }
    }.not_to raise_error
    # A seat outside the type's zone is refused too.
    expect {
      Ticketing::Inventory.reserve!(listing, { date_general => 1 }, seats: { date_general => [ b_row.first.id ] }) { }
    }.to raise_error(Ticketing::Inventory::SoldOut)

    # Release the hold: the seats come back.
    delete manage_ticket_listing_seat_hold_path(listing, hold)
    expect(hold.reload.released_at).to be_present
    expect(listing.inventory.remaining(tier: date_premium)).to eq(18)

    # One date can choose for itself.
    patch manage_ticket_listing_path(listing), params: { section: "seating", ticket_listing: { seating_mode: "general", seat_chart_id: "" } }
    expect(listing.reload.seated?).to be(false)
    expect(listing.inventory.capacity).to be_nil
    get manage_edit_ticket_listing_path(listing, section: "seating")
    expect(response.body).to include("This date sells:", "General admission", "Override", "for this date", "ticket_listing_seating_choice")
    # The one choice puts the date on a chart again, and back.
    patch manage_ticket_listing_path(listing), params: { section: "seating", ticket_listing: { own_seating: "1", seating_choice: chart.id } }
    expect(listing.reload).to have_attributes(seating_mode: "mixed", seat_chart_id: chart.id)
    patch manage_ticket_listing_path(listing), params: { section: "seating", ticket_listing: { own_seating: "1", seating_choice: "general" } }
    expect(listing.reload).to have_attributes(seating_mode: "general", seat_chart_id: nil)

    # The override switched off (its fields are disabled and send nothing):
    # the date follows its production again.
    patch manage_ticket_listing_path(listing), params: { section: "seating", ticket_listing: { own_seating: "0" } }
    expect(listing.reload).to have_attributes(seating_mode: nil, seat_chart_id: nil)
    expect(listing.seated?).to be(true)
  end

  # One plain choice, with no override switch (Tim, 2026-12-10).
  it "lets a production go back to general admission" do
    chart = draw_chart
    zone!(chart)
    get manage_edit_production_ticketing_path(production, section: "seating")
    card = Nokogiri::HTML(response.body).at_css("[data-settings-card='seating']")
    expect(card.text.squish).to include("Seating for Boylesque", "The Lodge's default chart", "Concert layout: 26 seats", "General admission")
    expect(card.text).not_to include("Override")
    expect(card.at_css("#production_ticketing_seating_choice_default")["checked"]).to be_present

    patch manage_update_production_ticketing_path(production, section: "seating"), params: { production_ticketing: { seating_choice: "general" } }
    expect(response).to redirect_to(manage_edit_production_ticketing_path(production, section: "seating"))
    expect(setup.reload).to have_attributes(seating_mode: "general", seat_chart_id: nil)
    expect(flash[:notice]).to eq("Saved. Boylesque sells general admission.")
  end

  # Tim, 2026-11-18: an archived location leaves 1.4's Rooms and seating tab
  # and the seat-chart pickers; whatever already points at it keeps it.
  describe "an archived location" do
    let!(:annex) { create(:location, organization: org, name: "The Old Annex") }
    let!(:annex_chart) { org.seat_charts.create!(location_space: annex.default_room, name: "Annex rows", status: "active") }

    it "is not on the Rooms and seating tab" do
      get manage_ticketing_settings_path(section: "rooms")
      expect(response.body).to include("The Lodge", "The Old Annex")

      annex.archive!
      get manage_ticketing_settings_path(section: "rooms")
      expect(response.body).to include("The Lodge")
      expect(response.body).not_to include("The Old Annex")
    end

    it "leaves the seat-chart pickers, except where its chart is already picked" do
      chart = draw_chart
      # A production chooses among its own room's charts, never another room's.
      get manage_edit_production_ticketing_path(production, section: "seating")
      expect(response.body).to include("Concert layout")
      expect(response.body).not_to include("Annex rows")

      annex.archive!
      expect(org.seat_charts.pickable).to contain_exactly(chart)
      get manage_edit_production_ticketing_path(production, section: "seating")
      expect(response.body).to include("Concert layout")
      expect(response.body).not_to include("Annex rows")
      get manage_edit_ticket_listing_path(listing, section: "seating")
      expect(response.body).to include("Concert layout")
      expect(response.body).not_to include("Annex rows")

      # A production and a date already on that chart keep it, and saving never blanks it.
      setup.update!(seating_mode: "reserved", seat_chart: annex_chart)
      expect(org.seat_charts.pickable(annex_chart.id)).to contain_exactly(chart, annex_chart)
      get manage_edit_production_ticketing_path(production, section: "seating")
      expect(response.body).to include("Annex rows")
      listing.update!(seating_mode: "reserved", seat_chart: annex_chart)
      get manage_edit_ticket_listing_path(listing, section: "seating")
      expect(response.body).to include("Seats on Annex rows")
    end

    it "keeps the room a past show had" do
      past = create(:show, production: production, location: annex, date_and_time: 3.days.ago)
      annex.archive!
      expect(past.reload.location_space).to eq(annex.default_room)
      expect(past.place_name).to eq("The Old Annex")
    end
  end

  it "keeps a chart that is in use, and lets an unused one go" do
    chart = draw_chart
    zone!(chart)
    delete manage_seat_chart_path(chart)
    expect(flash[:alert]).to include("Boylesque sells seats on Concert layout, as The Lodge's default chart.")
    expect(SeatChart.exists?(chart.id)).to be(true)

    spare = org.seat_charts.create!(location_space: room, name: "Spare")
    delete manage_seat_chart_path(spare)
    expect(SeatChart.exists?(spare.id)).to be(false)
  end
end
