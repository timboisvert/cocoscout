# frozen_string_literal: true

require "rails_helper"

# Tim, 2026-12-08: "we should be able to have a saved set ... our
# configuration A, B, and C ... 44 GA seats and 12 VIP seats ... it has the
# same description every time ... give each of them a simple name." Ticket
# sets live in Ticketing → Settings → Ticket sets; a production's Tickets tab
# and a contract's Tickets step start from one. A set is copied, never linked.
RSpec.describe "Ticket sets", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:location) { create(:location, organization: org, name: "Stars & Garters") }
  let!(:room) { location.location_spaces.create!(name: "Main Stage", capacity: 60) }
  let!(:production) { create(:production, organization: org, name: "Naughty List Revue") }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def doc = Nokogiri::HTML(response.body)

  def make_set(name: "A: General and VIP", room: self.room)
    set = org.ticket_sets.create!(name: name, location_space: room)
    general = set.types.create!(name: "General", price_cents: 2500, quantity: 44, position: 0)
    set.types.create!(name: "VIP Front Row", price_cents: 4000, quantity: 12, description: "Front row and a drink", position: 1)
    [ set, general ]
  end

  describe "in Ticketing settings" do
    it "is a section of its own, empty until a set is saved" do
      get manage_ticketing_settings_section_path(section: "sets")
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("nav[data-section-list]").css("a").map { |a| a.text.squish }).to include("Ticket sets")
      expect(response.body).to include("No ticket sets yet", manage_new_ticket_set_path)
    end

    it "shows each set under its room with its seats, prices, and what a full house is worth" do
      set, = make_set
      org.ticket_sets.create!(name: "Workshop").types.create!(name: "Student", quantity: 20)
      get manage_ticketing_settings_section_path(section: "sets")
      groups = doc.css("[data-ticket-set-group]").map { |g| g.at_css("h3").text.squish }
      expect(groups.first).to include("Main Stage", "60 seats")
      expect(groups.last).to eq("Any room")
      card = doc.at_css("[data-ticket-set='#{set.id}']")
      expect(card.text.squish).to include("A: General and VIP", "General 44 seats", "$25.00", "VIP Front Row 12 seats", "Front row and a drink", "$40.00",
                                          "56 of 60 seats", "full house $1,580.00")
      expect(card.at_css("[data-ticket-set-bar]")["aria-label"]).to eq("44 General and 12 VIP Front Row, 4 not in this set")
      expect(response.body).to include("Price set per production")
    end
  end

  describe "making and changing a set" do
    it "saves a new set from the same rows as a production's ticket types, with an empty price left empty" do
      get manage_new_ticket_set_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Leave a price empty to enter it for each production.")

      post manage_ticket_sets_path, params: { ticket_set: { name: "  A: General and VIP ", location_space_id: room.id, types_attributes: {
        "0" => { name: "General", price: "25", quantity: "44", position: 0, sells_at: "everywhere", description: "" },
        "1" => { name: "VIP Front Row", price: "", quantity: "12", position: 1, sells_at: "everywhere", description: "Front row and a drink" },
        "2" => { name: "", price: "", quantity: "", position: 2, sells_at: "everywhere" }
      } } }
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "sets"))
      set = org.ticket_sets.sole
      expect([ set.name, set.location_space ]).to eq([ "A: General and VIP", room ])
      expect(set.types.map { |t| [ t.name, t.price_cents, t.quantity, t.description ] })
        .to eq([ [ "General", 2500, 44, nil ], [ "VIP Front Row", nil, 12, "Front row and a drink" ] ])
    end

    it "changes a set, adds a bundle of one of its types, and says what changed" do
      set, general = make_set
      get manage_ticket_set_path(set)
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("[data-settings-card='set-seats']").text.squish).to include("Main Stage", "60 seats", "Not in this set4 seats", "$1,580.00", "44 at $25.00 and 12 at $40.00")

      patch manage_ticket_set_path(set), params: { ticket_set: { name: "A: General and VIP", location_space_id: "", types_attributes: {
        "0" => { id: general.id, name: "General", price: "30.00", quantity: "44", position: 0, sells_at: "everywhere" },
        "9" => { name: "4-pack", price: "100", admits: "4", bundle_of_tier_id: general.id, position: 5, sells_at: "online" }
      } } }
      expect(response).to redirect_to(manage_ticket_set_path(set))
      set.reload
      expect(set.location_space).to be_nil
      expect(general.reload.price_cents).to eq(3000)
      bundle = set.types.find_by!(name: "4-pack")
      expect([ bundle.bundle_of, bundle.admits, bundle.quantity, bundle.sells_at ]).to eq([ general, 4, nil, "online" ])
    end

    it "will not take a second set by the same name" do
      make_set
      post manage_ticket_sets_path, params: { ticket_set: { name: "a: general and vip", location_space_id: "" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Name has already been taken")
    end

    it "copies a set under a name of its own, and removes one without touching what started from it" do
      set, = make_set
      setup = ProductionTicketing.for(production)
      setup.update!(ticket_set: set)
      post manage_copy_ticket_set_path(set)
      copy = org.ticket_sets.find_by!(name: "Copy of A: General and VIP")
      expect(response).to redirect_to(manage_ticket_set_path(copy))
      expect(copy.types.map { |t| [ t.name, t.price_cents, t.quantity ] }).to eq([ [ "General", 2500, 44 ], [ "VIP Front Row", 4000, 12 ] ])

      delete manage_ticket_set_path(set)
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "sets"))
      expect(org.ticket_sets.pluck(:name)).to eq([ "Copy of A: General and VIP" ])
      expect(setup.reload.ticket_set_id).to be_nil
    end

    it "never opens another organization's set" do
      other = create(:organization, :pro).ticket_sets.create!(name: "Theirs")
      get manage_ticket_set_path(other)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "on a production's Tickets tab" do
    let(:tickets_tab) { manage_edit_production_ticketing_path(production, section: "tickets") }

    def with_bundle(set, general)
      set.types.create!(name: "4-pack", price_cents: 8000, admits: 4, bundle_of: general, position: 2)
    end

    it "opens as it always did while the organization has no sets" do
      get tickets_tab
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("[data-settings-card='ticket-set-choice']")).to be_nil
      expect(doc.at_css("[data-settings-card='tickets']")).to be_present
      expect(response.body).not_to include("Use a different set", "Save as a ticket set")
    end

    it "opens as a choice of sets, the room's first, and can still be entered by hand" do
      create(:show, production: production, location: location, location_space: room, date_and_time: 10.days.from_now)
      org.ticket_sets.create!(name: "Any old set").types.create!(name: "Student", quantity: 20)
      set, = make_set
      get tickets_tab
      choice = doc.at_css("[data-settings-card='ticket-set-choice']")
      expect(choice.css("h3").map { |h| h.text.squish }).to eq([ "For Main Stage, where this production plays", "Any room" ])
      expect(choice.css("[data-ticket-set-choice]").map { |c| c["data-ticket-set-choice"].to_i }.first).to eq(set.id)
      expect(choice.at_css("input[type=radio][checked]")["value"]).to eq(set.id.to_s)
      expect(choice.text.squish).to include("price entered here", "Enter them myself", "Start from this set")

      get manage_edit_production_ticketing_path(production, section: "tickets", enter: 1)
      expect(doc.at_css("[data-settings-card='ticket-set-choice']")).to be_nil
      expect(doc.at_css("[data-settings-card='tickets']")).to be_present
    end

    it "fills the form from the chosen set, saves nothing until Save, then remembers the set" do
      set, general = make_set
      with_bundle(set, general)
      get manage_edit_production_ticketing_path(production, section: "tickets", from_set: set.id)
      expect(response).to have_http_status(:ok)
      form = doc.at_css("[data-settings-card='tickets']")
      expect(form.at_css("[data-from-set-note]").text.squish).to include("A: General and VIP", "Nothing is saved until you do")
      names = form.css("[data-nested-form-target='children'] input[name$='[name]']").map { |i| i["value"] }
      expect(names).to eq([ "General", "VIP Front Row", "4-pack" ])
      expect(form.at_css("select[name$='[bundle_of_tier_id]'] option[selected]")["value"]).to eq("new:General")
      expect(production.reload.production_ticketing&.ticket_tiers.to_a).to be_empty

      patch manage_update_production_ticketing_path(production, section: "tickets"), params: { production_ticketing: { ticket_set_id: set.id, ticket_tiers_attributes: {
        "0" => { name: "General", price: "25.00", quantity: "44", position: 0, sells_at: "everywhere", description: "" },
        "1" => { name: "VIP Front Row", price: "45.00", quantity: "12", position: 1, sells_at: "everywhere", description: "Front row and a drink" },
        "2" => { name: "4-pack", price: "80.00", admits: "4", bundle_of_tier_id: "new:General", position: 2, sells_at: "everywhere" }
      } } }
      expect(response).to redirect_to(tickets_tab)
      setup = production.reload.production_ticketing
      expect(setup.ticket_set).to eq(set)
      tiers = setup.ticket_tiers.to_a
      expect(tiers.map { |t| [ t.name, t.price_cents, t.quantity, t.bundle_of&.name ] })
        .to eq([ [ "General", 2500, 44, nil ], [ "VIP Front Row", 4500, 12, nil ], [ "4-pack", 8000, nil, "General" ] ])
      expect(set.same_as?(setup)).to be(false)

      get tickets_tab
      expect(doc.at_css("[data-started-from-set]").text.squish).to eq("Started from A: General and VIP.")
      expect(response.body).to include("Use a different set", "Save as a ticket set")
      get manage_ticket_set_path(set)
      expect(doc.at_css("[data-settings-card='set-started']").text.squish).to include("1 production", "Naughty List Revue", "Changed since")
    end

    it "requires a price the set left empty" do
      set = org.ticket_sets.create!(name: "Workshop")
      set.types.create!(name: "Student", quantity: 20)
      get manage_edit_production_ticketing_path(production, section: "tickets", from_set: set.id)
      price = doc.at_css("[data-settings-card='tickets'] [data-nested-form-target='children'] input[name$='[price]']")
      expect([ price["value"], price["required"] ]).to eq([ nil, "required" ])
    end

    it "says a production is the same as its set until something differs" do
      set, = make_set
      setup = ProductionTicketing.for(production)
      set.rows.each { |row| setup.ticket_tiers.create!(row.except(:bundle_of_name)) }
      setup.update!(ticket_set: set)
      expect(set.same_as?(setup.reload)).to be(true)
      setup.ticket_tiers.first.update!(quantity: 40)
      expect(set.same_as?(setup.reload)).to be(false)
    end

    it "replaces the ticket types with another set's on Save, and stops offering that once a ticket is held" do
      set, = make_set
      other = org.ticket_sets.create!(name: "B: All general", location_space: room)
      other.types.create!(name: "General", price_cents: 2500, quantity: 60)
      setup = ProductionTicketing.for(production)
      old = setup.ticket_tiers.create!(name: "Early bird", price_cents: 1500, quantity: 10)
      setup.update!(ticket_set: set)

      get manage_edit_production_ticketing_path(production, section: "tickets", choose: 1)
      expect(doc.at_css("[data-settings-card='ticket-set-choice']").text.squish).to include("Keep what is here")
      get manage_edit_production_ticketing_path(production, section: "tickets", from_set: other.id)
      expect(doc.at_css("[data-from-set-note]").text.squish).to include("the ticket type here now is replaced")
      expect(doc.at_css("input[name='production_ticketing[ticket_tiers_attributes][old_#{old.id}][_destroy]']")["value"]).to eq("1")

      patch manage_update_production_ticketing_path(production, section: "tickets"), params: { production_ticketing: { ticket_set_id: other.id, ticket_tiers_attributes: {
        "old_#{old.id}" => { id: old.id, _destroy: "1" },
        "0" => { name: "General", price: "25.00", quantity: "60", position: 0, sells_at: "everywhere" }
      } } }
      setup.reload
      expect(setup.ticket_set).to eq(other)
      expect(setup.ticket_tiers.select { |t| t.archived_at.nil? }.map(&:name)).to eq([ "General" ])

      show = create(:show, production: production, date_and_time: 10.days.from_now)
      listing = create(:ticket_listing, show: show, organization: org)
      tier = listing.ticket_tiers.first || create(:ticket_tier, ticket_listing: listing)
      create(:ticket, ticket_listing: listing, ticket_tier: tier)
      get tickets_tab
      expect(response.body).not_to include("Use a different set")
      get manage_edit_production_ticketing_path(production, section: "tickets", from_set: set.id)
      expect(doc.at_css("[data-from-set-note]")).to be_nil
    end

    it "saves the production's ticket types as a set from its own window, named and for its room" do
      create(:show, production: production, location: location, location_space: room, date_and_time: 10.days.from_now)
      setup = ProductionTicketing.for(production)
      setup.ticket_tiers.create!(name: "General", price_cents: 3000, quantity: 44)
      get tickets_tab
      expect(response.body).to include("Save as a ticket set", "For Main Stage", "Naughty List Revue does not change.")

      post manage_ticket_sets_path, params: { from_production_id: production.id, back: "production", name: "Main Stage, holiday prices", for_room: "1" }
      expect(response).to redirect_to(tickets_tab)
      set = org.ticket_sets.sole
      expect([ set.name, set.location_space, set.types.map(&:price_cents) ]).to eq([ "Main Stage, holiday prices", room, [ 3000 ] ])

      post manage_ticket_sets_path, params: { from_production_id: production.id, back: "production", name: "main stage, holiday prices" }
      expect(org.ticket_sets.count).to eq(1)
      follow_redirect!
      expect(response.body).to include("You already have a ticket set called main stage, holiday prices.")
    end
  end

  describe "on a contract's Tickets step" do
    let!(:contract) { create(:contract, organization: org, contractor_name: "Velvet Hour Productions", status: "draft") }

    before { TicketingProfile.for(org).update!(enabled: true) }

    it "offers one button per priced set, the contract's room's first, each carrying its tiers" do
      org.ticket_sets.create!(name: "Any room set").types.create!(name: "Standing", price_cents: 1000)
      org.ticket_sets.create!(name: "Workshop").types.create!(name: "Student", quantity: 20)
      set, general = make_set
      set.types.create!(name: "4-pack", price_cents: 8000, admits: 4, bundle_of: general, position: 2)
      contract.update!(draft_data: contract.draft_data.merge("bookings" => [ { "space_id" => room.id.to_s } ]))

      get manage_tickets_contract_wizard_path(contract)
      expect(response).to have_http_status(:ok)
      buttons = doc.css("[data-ticket-sets] button")
      expect(buttons.map { |b| b.text.squish }).to eq([ "A: General and VIP", "Any room set" ])
      expect(buttons.first["data-action"]).to eq("click->contract-ticketing#useSet")
      expect(JSON.parse(buttons.first["data-tiers"])).to eq([ { "name" => "General", "price" => 25.0, "quantity" => 44 }, { "name" => "VIP Front Row", "price" => 40.0, "quantity" => 12 } ])
    end

    it "leaves out the sets that are for a room the contract is not scheduling" do
      make_set
      other_room = location.location_spaces.create!(name: "The Cellar", capacity: 30)
      org.ticket_sets.create!(name: "Cellar prices", location_space: other_room).types.create!(name: "General", price_cents: 1500, quantity: 30)
      org.ticket_sets.create!(name: "Any room set").types.create!(name: "Standing", price_cents: 1000)
      names = -> { get manage_tickets_contract_wizard_path(contract); doc.css("[data-ticket-sets] button").map { |b| b.text.squish } }

      contract.update!(draft_data: contract.draft_data.merge("bookings" => [ { "location_id" => room.location_id.to_s, "space_id" => room.id.to_s } ]))
      expect(names.call).to eq([ "A: General and VIP", "Any room set" ])

      contract.update!(draft_data: contract.draft_data.merge("bookings" => [ { "location_id" => room.location_id.to_s, "space_id" => other_room.id.to_s } ]))
      expect(names.call).to eq([ "Cellar prices", "Any room set" ])

      # The entire venue takes every room in it, so each room's sets fit.
      contract.update!(draft_data: contract.draft_data.merge("bookings" => [ { "location_id" => room.location_id.to_s, "space_id" => "" } ]))
      expect(names.call).to contain_exactly("A: General and VIP", "Cellar prices", "Any room set")
    end

    it "shows nothing about sets while there are none" do
      get manage_tickets_contract_wizard_path(contract)
      expect(doc.at_css("[data-ticket-sets]")).to be_nil
    end
  end

  describe "saving a production's ticket types as a set" do
    it "copies them as they are and leaves the production alone" do
      setup = ProductionTicketing.for(production)
      general = setup.ticket_tiers.create!(name: "General", price_cents: 2500, quantity: 60, position: 0)
      setup.ticket_tiers.create!(name: "4-pack", price_cents: 8000, admits: 4, bundle_of: general, position: 1)
      get manage_ticketing_settings_section_path(section: "sets")
      expect(doc.at_css("[data-ticket-set-from-production] select").text).to include("Naughty List Revue")

      post manage_ticket_sets_path, params: { from_production_id: production.id }
      set = org.ticket_sets.sole
      expect(response).to redirect_to(manage_ticket_set_path(set))
      expect(set.name).to eq("Naughty List Revue")
      expect(set.types.map { |t| [ t.name, t.price_cents, t.quantity, t.admits, t.bundle_of&.name ] })
        .to eq([ [ "General", 2500, 60, 1, nil ], [ "4-pack", 8000, nil, 4, "General" ] ])
      expect(setup.reload.ticket_tiers.count).to eq(2)
    end
  end
end
