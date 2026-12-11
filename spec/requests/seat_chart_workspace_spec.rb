# frozen_string_literal: true

require "rails_helper"

# A seat chart's page is its designer (Tim, 2026-12-11: "shouldn't editing
# it open in the big designer?"). The chart is drawn there and nowhere
# else; there is no draft step; a chart is archived, brought back, and
# deleted from the designer. What the designer saves is in
# seat_chart_document_spec.rb.
RSpec.describe "A seat chart's page", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let!(:location) { create(:location, organization: org, name: "The Lodge") }
  let(:room) { location.default_room }
  let(:chart) { org.seat_charts.create!(location_space: room, name: "Cabaret") }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  it "starts a new chart in the designer, ready to be chosen, with a stage on it" do
    get manage_new_seat_chart_path(room_id: room.id)
    expect(response).to have_http_status(:ok)

    post manage_seat_charts_path, params: { seat_chart: { location_space_id: room.id, name: "Concert layout" } }
    made = org.seat_charts.find_by!(name: "Concert layout")
    expect(response).to redirect_to(manage_design_seat_chart_path(made))
    expect(made.status).to eq("active")
    expect(made.labels.pluck(:kind, :text)).to eq([ [ "stage", "Stage" ] ])
    expect(SeatChart.pickable).to include(made)

    follow_redirect!
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-controller='seat-designer']")).to be_present
    expect(response.body).to include("This room is empty.")
    expect(page.at_css("body").text).not_to match(/draft|Make it active/i)
  end

  it "opens the designer from the chart's own address and from Rooms and seating" do
    get manage_seat_chart_path(chart)
    expect(response).to redirect_to(manage_design_seat_chart_path(chart))

    get manage_ticketing_settings_path(section: "rooms")
    link = Nokogiri::HTML(response.body).at_css("a[href='#{manage_design_seat_chart_path(chart)}']")
    expect(link.text.squish).to eq("Design")
    # A full page load: the designer has a layout of its own.
    expect(link["data-turbo"]).to eq("false")
    expect(response.body).not_to include(">Arrange<")
  end

  it "leads back to the production it was opened from" do
    production = create(:production, organization: org, name: "Boylesque")
    get manage_design_seat_chart_path(chart, production_id: production.id)
    back = Nokogiri::HTML(response.body).at_css("header a")
    expect(back["href"]).to eq(manage_edit_production_ticketing_path(production, section: "seating"))
    expect(back.text.squish).to eq("Boylesque: seating")

    get manage_design_seat_chart_path(chart)
    back = Nokogiri::HTML(response.body).at_css("header a")
    expect(back["href"]).to eq(manage_ticketing_settings_path(section: "rooms"))
    expect(back.text.squish).to eq("Rooms and seating")
  end

  it "has what the designer works with: marking seats, the seat order, how tables sell, and the chart's own settings" do
    get manage_design_seat_chart_path(chart)
    page = Nokogiri::HTML(response.body)
    expect(page.css("[data-designer-do]").map { |button| button["data-designer-do"] }).to include("mark", "mark-accept", "order", "order-up", "order-down", "chart", "delete", "turn", "chair")
    expect(page.css("[data-mark-kind]").map { |radio| radio["value"] }).to eq(Seat::KINDS)
    expect(page.css("#add-tables-sale option").map { |option| option["value"] }).to eq(SeatSection::TABLE_SALES)
    expect(page.at_css("[data-designer-modal='chart']").text).to include("Archive this chart", "Nothing sells on this chart yet, so it can be deleted.")
    # No native confirms, and every checkbox is pink.
    expect(response.body).not_to include("turbo_confirm", "data-turbo-confirm")
    expect(page.css("input[type=checkbox]").map { |box| box["class"].to_s }).to all(include("accent-pink-500"))
  end

  it "copies a chart: every seat where it is and marked as it is, with no prices, and the first chart left as it was" do
    stage = chart.labels.first
    stage.update!(shape: "rounded", width: 240, height: 180)
    rows = chart.sections.create!(name: "Risers", kind: "rows", position: 1)
    rows.add_rows!(count: 2, per_row: 4, first_row: "A")
    rows.update!(arrangement: { "free" => true, "profile" => { "kind" => "rows", "shape" => "around", "around" => stage.key } })
    rows.seats.find_by!(row_label: "A", number: 1).update!(kind: "wheelchair", note: "By the door")
    rows.seats.find_by!(row_label: "B", number: 4).update!(killed: true)
    tables = chart.sections.create!(name: "Floor", kind: "tables", position: 2, tables_per_row: 2, table_sale: "party", party_minimum: 2)
    tables.add_rows!(count: 2, per_row: 4, first_row: "T1")
    chart.sections.create!(name: "Bar rail", kind: "standing", position: 3, standing_capacity: 20).layout!
    places = ->(one) { one.reload.sections.flat_map { |section| section.seats.order(:row_label, :number).map { |seat| [ section.name, seat.label, seat.x, seat.y, seat.kind, seat.killed, seat.note, seat.best_rank ] } } }
    before = places.call(chart)
    version = chart.reload.lock_version

    get manage_design_seat_chart_path(chart)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-designer-do='copy-chart']")).to be_present
    expect(page.at_css("form[data-designer='copy-form']")["action"]).to eq(manage_copy_seat_chart_path(chart))

    expect { post manage_copy_seat_chart_path(chart) }.to change { org.seat_charts.count }.by(1)
    twin = org.seat_charts.find_by!(name: "Cabaret copy")
    expect(response).to redirect_to(manage_design_seat_chart_path(twin))
    follow_redirect!
    expect(Nokogiri::HTML(response.body).at_css("[data-designer='toast']").text).to include("This is a copy of Cabaret.")

    expect(twin).to have_attributes(location_space: room, status: "active")
    expect(places.call(twin)).to eq(before)
    expect(twin.sections.map { |section| [ section.name, section.kind, section.x, section.y, section.width, section.height, section.standing_capacity, section.table_sale, section.party_minimum ] })
      .to eq(chart.sections.map { |section| [ section.name, section.kind, section.x, section.y, section.width, section.height, section.standing_capacity, section.table_sale, section.party_minimum ] })
    expect(twin.sections.find_by!(name: "Floor").tables.count).to eq(2)
    # It has keys of its own, and its rows point at its own stage.
    expect(twin.sections.pluck(:key) & chart.sections.pluck(:key)).to be_empty
    expect(twin.seats.pluck(:key) & chart.seats.pluck(:key)).to be_empty
    copied = twin.labels.sole
    expect(copied).to have_attributes(kind: "stage", shape: "rounded", width: 240, height: 180)
    expect(copied.key).not_to eq(stage.key)
    expect(twin.sections.find_by!(name: "Risers").arrangement.dig("profile", "around")).to eq(copied.key)
    # The first chart is as it was.
    expect(chart.reload.lock_version).to eq(version)
    expect(places.call(chart)).to eq(before)

    # A second copy takes a name no chart of the room has.
    post manage_copy_seat_chart_path(chart)
    expect(org.seat_charts.where(location_space: room).pluck(:name)).to contain_exactly("Cabaret", "Cabaret copy", "Cabaret copy 2")
  end

  it "starts a new chart as a copy of another of the room's charts, and never of another room's" do
    chart.sections.create!(name: "Risers", kind: "rows", position: 1).add_rows!(count: 2, per_row: 4, first_row: "A")
    elsewhere = org.seat_charts.create!(location_space: create(:location, organization: org, name: "The Annex").default_room, name: "Annex rows")
    elsewhere.sections.create!(name: "Annex block", kind: "rows", position: 1).add_rows!(count: 1, per_row: 2, first_row: "A")

    get manage_new_seat_chart_path(room_id: room.id)
    options = Nokogiri::HTML(response.body).css("#seat-chart-copy-of option").map { |option| [ option.text, option["value"] ] }
    expect(options).to eq([ [ "An empty room", "" ], [ "A copy of Cabaret (#{chart.summary})", chart.id.to_s ] ])

    post manage_seat_charts_path, params: { seat_chart: { location_space_id: room.id, name: "Thrust" }, copy_of: chart.id }
    made = org.seat_charts.find_by!(name: "Thrust")
    expect(response).to redirect_to(manage_design_seat_chart_path(made))
    expect(made.seats.count).to eq(8)
    expect(made.labels.pluck(:kind)).to eq([ "stage" ])

    # Another room's chart is not one of the choices: the chart starts empty.
    post manage_seat_charts_path, params: { seat_chart: { location_space_id: room.id, name: "In the round" }, copy_of: elsewhere.id }
    expect(org.seat_charts.find_by!(name: "In the round").seats.count).to eq(0)

    # A room with no chart yet is not asked.
    empty_room = create(:location, organization: org, name: "The Loft").default_room
    get manage_new_seat_chart_path(room_id: empty_room.id)
    expect(Nokogiri::HTML(response.body).at_css("#seat-chart-copy-of")).to be_nil
  end

  it "shows the chart as a picture where there is no room for the designer" do
    get manage_design_seat_chart_path(chart)
    page = Nokogiri::HTML(response.body)
    holder = page.at_css("[data-controller='seat-designer']")
    expect(holder.at_css("svg[data-seat-designer-target='picture']")).to be_present
    expect(holder.at_css("[data-seat-designer-target='designer']")["class"]).to include("hidden md:flex")
    expect(holder.text).to include("Designing a seat chart needs a wider screen.")
    # Lining up, spacing evenly, and adding a seat to a row are in the selection's bar.
    expect(page.css("[data-designer='line'] [data-designer-do]").map { |button| button["data-designer-do"] })
      .to eq(%w[line-left line-center line-right line-top line-middle line-bottom space-across space-down])
    expect(page.at_css("[data-designer='seat'] [data-designer-do='seat']")).to be_present
  end

  describe "a room's charts on Rooms and seating" do
    let(:setting) { RoomTicketingSetting.for(room) }
    let!(:cabaret) { chart.tap { |one| one.sections.create!(name: "Floor", kind: "rows", position: 1).add_rows!(count: 2, per_row: 4, first_row: "A") } }
    let!(:concert) { org.seat_charts.create!(location_space: room, name: "Concert").tap { |one| one.sections.create!(name: "Pit", kind: "standing", position: 1, standing_capacity: 30).layout! } }
    let(:production) { create(:production, organization: org, name: "Boylesque") }
    let(:rooms_path) { manage_ticketing_settings_section_path(section: "rooms") }

    def card = Nokogiri::HTML(response.body).at_css("[data-settings-card='room-#{room.id}']")
    def row(one) = card.at_css("[data-chart-row='#{one.id}']")

    it "lists each chart with its picture, what it holds, and where it is used, the default chart first" do
      ProductionTicketing.create!(production: production, organization: org, enabled: true, seating_mode: "mixed", seat_chart: concert)
      TicketSet.create!(organization: org, name: "Cabaret prices", seat_chart: cabaret, location_space: room)
      get rooms_path
      expect(card.css("[data-room-charts] > ul > li").map { |li| li["data-chart-row"].to_i }).to eq([ cabaret.id, concert.id ])
      expect(row(cabaret).text.squish).to include("Cabaret", "The default chart", "8 seats", "1 ticket set")
      expect(row(cabaret).at_css("svg[data-controller='seat-chart-picture']")["data-seat-chart-picture-box-value"].split.size).to eq(4)
      # The room sells by count, so nothing says it sells on the default chart yet.
      expect(row(cabaret).text).not_to include("sells seats on this chart")
      expect(row(concert).text.squish).to include("standing room for 30", "Boylesque uses it")
      expect(row(concert).text).not_to include("The default chart")
      # The default chart has no button to make it so; the other has.
      expect(row(cabaret).at_css("form[action*='default-chart']")).to be_nil
      expect(row(concert).at_css("form[action='#{manage_ticketing_settings_room_default_chart_path(room, chart_id: concert.id)}']")).to be_present
      expect(row(concert).css("button").map { |one| one.text.squish }.reject(&:blank?)).to eq([ "Make this the default", "Design", "Copy", "Archive" ])
      # A new chart is named in a modal, and can start as a copy.
      modal = Nokogiri::HTML(response.body).at_css("#new-chart-room-#{room.id}")
      expect(modal.at_css("h3").text).to eq("New chart for The Lodge")
      expect(modal.css("select[name='copy_of'] option").map(&:text)).to eq([ "An empty room", "A copy of Cabaret", "A copy of Concert" ])
      expect(modal.at_css("input[name='seat_chart[location_space_id]']")["value"]).to eq(room.id.to_s)
    end

    it "sells seats on the default chart, and makes another chart the default" do
      patch manage_ticketing_settings_room_path(room), params: { room_ticketing_setting: { seating_choice: "seats" } }
      expect(setting.reload).to have_attributes(seating_mode: "reserved", default_seat_chart_id: cabaret.id)
      get rooms_path
      expect(row(cabaret).text.squish).to include("The Lodge sells seats on this chart")

      # The other chart has a standing area: the room sells seats and standing on it.
      post manage_ticketing_settings_room_default_chart_path(room, chart_id: concert.id)
      expect(response).to redirect_to(rooms_path)
      expect(flash[:notice]).to eq("Concert is The Lodge's default chart. The Lodge sells seats on it.")
      expect(setting.reload).to have_attributes(seating_mode: "mixed", default_seat_chart_id: concert.id)

      # A chart with nothing to sell can't be what a room sells seats on.
      empty = org.seat_charts.create!(location_space: room, name: "Not drawn yet")
      post manage_ticketing_settings_room_default_chart_path(room, chart_id: empty.id)
      expect(flash[:alert]).to eq("The Lodge sells seats on its default chart. Not drawn yet has no seats or standing room yet. Add them in the designer first.")
      expect(setting.reload.default_seat_chart_id).to eq(concert.id)

      # Another room's chart, an archived chart, and another organization's are refused.
      elsewhere = org.seat_charts.create!(location_space: create(:location, organization: org, name: "The Annex").default_room, name: "Annex rows")
      cabaret.update!(status: "archived")
      [ elsewhere, cabaret, create(:organization).seat_charts.create!(location_space: create(:location).default_room, name: "Theirs") ].each do |one|
        post manage_ticketing_settings_room_default_chart_path(room, chart_id: one.id)
        expect(flash[:alert]).to eq("That chart can't be chosen.")
      end
      expect(setting.reload.default_seat_chart_id).to eq(concert.id)
    end

    it "keeps the room's choice while a date has seats sold on the default chart" do
      setting.update!(seating_mode: "reserved")
      setup = ProductionTicketing.create!(production: production, organization: org, enabled: true)
      setup.ticket_tiers.create!(name: "General", price_cents: 2_000, position: 0)
      show = create(:show, production: production, location: location, date_and_time: 20.days.from_now)
      ProductionTicketingDates.sync!(setup)
      listing = TicketListing.find_by!(show: show)
      expect(listing).to have_attributes(seated?: true, effective_seat_chart: cabaret)
      seat = cabaret.seats.first
      order = create(:ticket_order, ticket_listing: listing, organization: org, status: "paid")
      create(:ticket, ticket_order: order, ticket_listing: listing, ticket_tier: listing.ticket_tiers.first, seat: seat, seat_section: seat.seat_section, status: "valid")
      expect(setting.dates_with_seats_sold).to eq([ listing ])

      words = "1 date has seats sold on Cabaret. Give it its own seating choice first, or refund and move those tickets."
      post manage_ticketing_settings_room_default_chart_path(room, chart_id: concert.id)
      expect(flash[:alert]).to eq(words)
      patch manage_ticketing_settings_room_path(room), params: { room_ticketing_setting: { seating_choice: "general" } }
      expect(flash[:alert]).to eq(words)
      expect(setting.reload).to have_attributes(seating_mode: "reserved", default_seat_chart_id: cabaret.id)
      # The chart the room sells seats on is not archived or deleted from under it.
      post manage_status_seat_chart_path(cabaret, status: "archived", from: "rooms")
      expect(response).to redirect_to(rooms_path)
      expect(flash[:alert]).to eq("The Lodge sells seats on Cabaret. Make another chart The Lodge's default chart, or change The Lodge to general admission, first.")
      expect(cabaret.reload).not_to be_archived

      # A date that chose its own chart holds nothing.
      listing.update!(seating_mode: "reserved", seat_chart: cabaret)
      expect(setting.dates_with_seats_sold).to be_empty
      post manage_ticketing_settings_room_default_chart_path(room, chart_id: concert.id)
      expect(setting.reload.default_seat_chart_id).to eq(concert.id)
    end

    it "sells seats only on a chart that has a seat or standing room" do
      concert.destroy!
      cabaret.sections.destroy_all
      get rooms_path
      expect(card.at_css("#room_#{room.id}_seating_choice_seats")["disabled"]).to be_present
      expect(card.text.squish).to include("Cabaret has no seats or standing room yet. Add them in the designer first.")
      patch manage_ticketing_settings_room_path(room), params: { room_ticketing_setting: { seating_choice: "seats" } }
      expect(flash[:alert]).to eq("Cabaret has no seats or standing room yet. Add them in the designer first.")
      expect(setting.reload.seating_mode).to eq("general")
    end

    it "archives and brings back from the list, handing the default on to the room's next chart" do
      post manage_status_seat_chart_path(cabaret, status: "archived", from: "rooms")
      expect(response).to redirect_to(rooms_path)
      expect(flash[:notice]).to eq("Cabaret is archived.")
      expect(setting.reload).to have_attributes(default_seat_chart_id: concert.id, seating_mode: "general")
      get rooms_path
      expect(card.css("[data-room-charts] > ul > li").map { |li| li["data-chart-row"].to_i }).to eq([ concert.id ])
      archived = card.at_css("[data-room-archived]")
      expect(archived.at_css("summary").text).to eq("1 archived chart")
      expect(archived.at_css("form[action='#{manage_status_seat_chart_path(cabaret, status: "active", from: "rooms")}']")).to be_present

      post manage_status_seat_chart_path(cabaret, status: "active", from: "rooms")
      expect(flash[:notice]).to eq("Cabaret is back with the room's charts.")
      expect(setting.reload.default_seat_chart_id).to eq(concert.id)

      # The last chart archived leaves the room with no default; one brought back takes it.
      [ cabaret, concert ].each { |one| post manage_status_seat_chart_path(one, status: "archived", from: "rooms") }
      expect(setting.reload).to have_attributes(default_seat_chart_id: nil, seating_mode: "general")
      post manage_status_seat_chart_path(concert, status: "active", from: "rooms")
      expect(setting.reload.default_seat_chart_id).to eq(concert.id)
      # Deleted, the default goes to none again.
      delete manage_seat_chart_path(concert)
      expect(setting.reload.default_seat_chart_id).to be_nil
    end
  end

  it "archives a chart and brings it back" do
    post manage_status_seat_chart_path(chart, status: "archived")
    expect(response).to redirect_to(manage_design_seat_chart_path(chart))
    expect(chart.reload).to be_archived
    expect(SeatChart.pickable).not_to include(chart)
    follow_redirect!
    expect(response.body).to include("This chart is archived.", "Bring it back", "· Archived")

    post manage_status_seat_chart_path(chart, status: "active")
    expect(chart.reload).to be_active
    post manage_status_seat_chart_path(chart, status: "draft")
    expect(chart.reload).to be_active
  end

  it "deletes a chart nothing sells on, and keeps one that is in use" do
    delete manage_seat_chart_path(chart)
    expect(response).to redirect_to(manage_ticketing_settings_path(section: "rooms"))
    expect(SeatChart.exists?(chart.id)).to be(false)

    used = org.seat_charts.create!(location_space: room, name: "On sale")
    ProductionTicketing.create!(production: create(:production, organization: org), organization: org, enabled: true, seating_mode: "reserved", seat_chart: used)
    get manage_design_seat_chart_path(used)
    expect(response.body).to include("so it can&#39;t be deleted").or include("so it can't be deleted")
    expect(Nokogiri::HTML(response.body).at_css("[data-designer-do='delete']")).to be_nil
    delete manage_seat_chart_path(used)
    expect(SeatChart.exists?(used.id)).to be(true)
  end

  it "is closed to another organization's manager" do
    other_owner = create(:user, password: password)
    other = create(:organization, :pro, owner: other_owner)
    create(:organization_role, :manager, user: other_owner, organization: other)
    theirs = other.seat_charts.create!(location_space: create(:location, organization: other).default_room, name: "Theirs")
    get manage_design_seat_chart_path(theirs)
    expect(response).to have_http_status(:not_found)
    delete manage_seat_chart_path(theirs)
    expect(response).to have_http_status(:not_found)
    expect(SeatChart.exists?(theirs.id)).to be(true)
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
          params: { production_ticketing: { seating_choice: choice }, zone_map: map.to_json }
    expect(response).to redirect_to(manage_edit_production_ticketing_path(production, section: "seating"))
    [ premium, standard, student ].each(&:reload)
  end

  it "saves each type's rows, gives a seat one owner, and prices a full house" do
    paint!({ owners: { premium.id => { orchestra.id => %w[A B] }, standard.id => { orchestra.id => %w[B C D], floor.id => "all" } },
             good_in: { student.id => [ standard.id ] } })
    # One choice sets the way of selling from the chart itself: the room's default chart.
    expect(setup.reload).to have_attributes(seat_chart_id: nil, seating_mode: "mixed")
    expect(setup.chosen_chart).to eq(chart)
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
    expect(response.body).to include("Prices on Full house", "A full house at these prices is", "$1,620.00", "A lower price that owns no seats", "Seating for The Winter&#39;s Tale")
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
    expect(response.body).to include("Give this date its own prices to choose them for this date alone.")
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
    expect(response.body).to include("data-zone-painter-map-value", "Prices on Full house")
    patch manage_ticket_listing_path(listing), params: { section: "seating", ticket_listing: { own_seating: "0" },
      zone_map: { owners: { date_premium.id => { orchestra.id => %w[A B] }, date_standard.id => { orchestra.id => %w[C D], floor.id => "all" } }, good_in: { date_student.id => [ date_standard.id ] } }.to_json }
    expect(date_premium.reload.zones.sole.row_labels).to eq(%w[A B])
    expect(listing.reload.inventory.remaining(tier: date_premium)).to eq(12)
    # The production's own are as they were.
    expect(premium.reload.zones.sole.row_labels).to eq(%w[A])
  end

  it "goes back to general admission with the one choice, and an unreadable map changes nothing" do
    paint!({ owners: { premium.id => { orchestra.id => "all" } }, good_in: {} })
    patch manage_update_production_ticketing_path(production, section: "seating"), params: { production_ticketing: { seating_choice: chart.id }, zone_map: "not json" }
    expect(premium.reload.zones.count).to eq(1)

    paint!({ owners: {}, good_in: {} }, choice: "general")
    expect(setup.reload).to have_attributes(seat_chart_id: nil, seating_mode: "general")
    expect(setup.charts_in_play).to eq([])
  end

  # A production's Seating tab (Tim, 2026-12-10): one choice among its room's
  # charts, then its prices on that chart and the chart's ticket sets.
  describe "a production's chart and its ticket sets" do
    let!(:concert) do
      org.seat_charts.create!(location_space: room, name: "Concert", status: "active").tap do |c|
        c.sections.create!(name: "Rows", kind: "rows", position: 1).add_rows!(count: 2, per_row: 5, first_row: "A", first_number: 1)
      end
    end
    let(:seating_path) { manage_edit_production_ticketing_path(production, section: "seating") }

    def choose(choice, of: production)
      patch manage_update_production_ticketing_path(of, section: "seating"), params: { production_ticketing: { seating_choice: choice } }
    end

    def card = Nokogiri::HTML(response.body).at_css("[data-settings-card='seating']")

    def sell_a_seat(on, seat = nil)
      order = create(:ticket_order, ticket_listing: on, organization: org, status: "paid")
      create(:ticket, ticket_order: order, ticket_listing: on, ticket_tier: on.ticket_tiers.first, seat: seat, seat_section: seat&.seat_section, status: "valid")
    end

    it "chooses the room's default chart, another of the room's charts, or general admission" do
      listing
      get seating_path
      expect(card.text.squish).to include("Seating for The Winter's Tale", "The Playhouse's default chart", "Full house: 24 seats", "Another of The Playhouse's charts", "Concert", "General admission")
      expect(card.text).not_to include("Override")
      # The room sells general admission and the production has never chosen, so it does too.
      expect(card.at_css("#production_ticketing_seating_choice_general")["checked"]).to be_present
      expect(listing.seated?).to be(false)

      choose("default")
      expect(flash[:notice]).to eq("Saved. The Winter's Tale sells seats on Full house.")
      expect(setup.reload).to have_attributes(seating_mode: "mixed", seat_chart_id: nil)
      expect(TicketListing.find(listing.id).effective_seat_chart).to eq(chart)
      # The chart can't be archived or deleted from under it.
      post manage_status_seat_chart_path(chart, status: "archived", from: "rooms")
      expect(flash[:alert]).to eq("The Winter's Tale sells seats on Full house, as The Playhouse's default chart. Make another chart The Playhouse's default chart, or change its seating, first.")
      delete manage_seat_chart_path(chart)
      expect(chart.reload).to be_active
      # It goes on to whichever chart is the room's default.
      RoomTicketingSetting.for(room).update!(default_seat_chart: concert)
      expect(TicketListing.find(listing.id).effective_seat_chart).to eq(concert)
      RoomTicketingSetting.for(room).update!(default_seat_chart: chart)

      choose(concert.id)
      expect(flash[:notice]).to eq("Saved. The Winter's Tale sells seats on Concert.")
      expect(setup.reload).to have_attributes(seating_mode: "reserved", seat_chart_id: concert.id)
      get seating_path
      expect(card.at_css("#production_ticketing_seating_choice_#{concert.id}")["checked"]).to be_present
      expect(response.body).to include("Prices on Concert")

      choose("general")
      expect(flash[:notice]).to eq("Saved. The Winter's Tale sells general admission.")
      expect(setup.reload).to have_attributes(seating_mode: "general", seat_chart_id: nil)
      expect(TicketListing.find(listing.id).seated?).to be(false)

      # Another room's chart and a chart with nothing on it are refused.
      elsewhere = org.seat_charts.create!(location_space: create(:location, organization: org, name: "The Annex").default_room, name: "Annex rows")
      choose(elsewhere.id)
      expect(flash[:alert]).to eq("That chart can't be chosen.")
      empty = org.seat_charts.create!(location_space: room, name: "Not drawn yet")
      choose(empty.id)
      expect(flash[:alert]).to eq("Not drawn yet has no seats or standing room yet. Add them in the designer first.")
      expect(setup.reload.seating_mode).to eq("general")
    end

    it "sells a date in another room on that room's own default chart" do
      annex = create(:location, organization: org, name: "The Annex")
      annex_chart = org.seat_charts.create!(location_space: annex.default_room, name: "Annex rows").tap do |c|
        c.sections.create!(name: "Rows", kind: "rows", position: 1).add_rows!(count: 1, per_row: 4, first_row: "A", first_number: 1)
      end
      create(:show, production: production, location: location, date_and_time: 22.days.from_now.change(hour: 19))
      away = create(:show, production: production, location: annex, date_and_time: 25.days.from_now.change(hour: 19))
      ProductionTicketingDates.sync!(setup)

      choose(concert.id)
      expect(TicketListing.find_by!(show: show).effective_seat_chart).to eq(concert)
      expect(TicketListing.find_by!(show: away).effective_seat_chart).to eq(annex_chart)
      expect(setup.reload.charts_in_play).to contain_exactly(concert, annex_chart)
      get seating_path
      expect(card.at_css("[data-other-rooms]").text.squish).to include("The Winter's Tale also has dates in The Annex.")
      expect(response.body).to include("Prices on each chart")
    end

    it "keeps its chart while a date has seats sold on it" do
      choose("default")
      sell_a_seat(listing, chart.seats.first)
      choose(concert.id)
      expect(flash[:alert]).to eq("1 date has seats sold on Full house. Give it its own seating choice first, or refund and move those tickets.")
      expect(setup.reload).to have_attributes(seating_mode: "mixed", seat_chart_id: nil)
      choose("general")
      expect(flash[:alert]).to include("1 date has seats sold on Full house.")
      expect(setup.reload.seating_mode).to eq("mixed")
    end

    it "saves its prices as a ticket set for the chart, and another production starts from it" do
      paint!({ owners: { premium.id => { orchestra.id => %w[A] }, standard.id => { orchestra.id => %w[B C D], floor.id => "all" } }, good_in: { student.id => [ standard.id ] } })
      get seating_path
      expect(response.body).to include("Prices on Full house", "Save as a ticket set")
      expect(response.body).not_to include("Start from a ticket set")
      post manage_ticket_sets_path, params: { from_production_id: production.id, name: "Weekend prices", for_room: "1", back: "seating" }
      expect(response).to redirect_to(seating_path)
      expect(flash[:notice]).to eq("Saved as the ticket set Weekend prices for Full house. The Winter's Tale did not change.")
      set = org.ticket_sets.find_by!(name: "Weekend prices")
      expect(set).to have_attributes(seat_chart_id: chart.id, location_space_id: room.id)
      expect(set.painted?).to be(true)

      # Another production in the same room, on the same chart, starts from it.
      other = create(:production, organization: org, name: "Pericles")
      theirs = ProductionTicketing.create!(production: other, organization: org, enabled: true)
      theirs.ticket_tiers.create!(name: "Everyone", price_cents: 1_000, position: 0)
      create(:show, production: other, location: location, date_and_time: 30.days.from_now.change(hour: 19))
      ProductionTicketingDates.sync!(theirs)
      their_path = manage_update_production_ticketing_path(other, section: "seating")
      choose("default", of: other)
      get manage_edit_production_ticketing_path(other, section: "seating")
      expect(response.body).to include("Start from a ticket set", "Weekend prices", "Premium $58.00, Standard $42.00, and Student $32.00")

      patch their_path, params: { ticket_set_id: set.id }
      expect(flash[:notice]).to eq("Pericles now has the ticket types and prices in Weekend prices. Changes here leave the ticket set as it is.")
      tiers = theirs.reload.ticket_tiers.active.sort_by(&:position)
      expect(tiers.map(&:name)).to eq(%w[Premium Standard Student])
      expect(tiers.first.zones.sole).to have_attributes(seat_section_id: orchestra.id, row_labels: %w[A])
      expect(tiers.last.good_in_tier_ids).to eq([ tiers.second.id ])
      expect(theirs.ticket_set).to eq(set)
      their_date = TicketListing.find_by!(production: other)
      expect(their_date.ticket_tiers.active.map(&:name)).to contain_exactly("Premium", "Standard", "Student")
      # The set is as it was, and so is the production it came from.
      expect(set.reload.types.map(&:name)).to eq(%w[Premium Standard Student])
      expect(premium.reload.zones.sole.row_labels).to eq(%w[A])

      # With a ticket held, the ticket types stay as they are.
      sell_a_seat(their_date)
      patch their_path, params: { ticket_set_id: set.id }
      expect(flash[:alert]).to eq("Tickets are already held for Pericles, so its ticket types stay as they are.")
      get manage_edit_production_ticketing_path(other, section: "seating")
      expect(response.body).to include("Tickets are held, so starting from a ticket set is closed.")

      # A set that isn't for its chart is refused.
      loose = org.ticket_sets.create!(name: "Loose")
      patch manage_update_production_ticketing_path(production, section: "seating"), params: { ticket_set_id: loose.id }
      expect(flash[:alert]).to eq("That ticket set isn't for a chart The Winter's Tale sells on.")
      expect(setup.reload.ticket_tiers.active.map(&:name)).to contain_exactly("Premium", "Standard", "Student")
    end
  end
end
