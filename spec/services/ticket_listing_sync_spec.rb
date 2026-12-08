# frozen_string_literal: true

require "rails_helper"

# A contract answers the Tickets question for its production: on CocoScout
# (on sale, or set up with sales closed) with the contract's prices, seats and
# codes, kept in step when the contract is amended without ever changing what
# a buyer bought; or not on CocoScout, pointing where tickets are sold.
RSpec.describe TicketListingSync do
  # Ticketing is enabled (the box office is on): only then does a contract
  # put its nights on CocoScout.
  let(:org) { create(:organization, :pro).tap { |organization| TicketingProfile.for(organization).update!(enabled: true) } }
  let(:location) { create(:location, organization: org) }
  let(:nights) { [ 10.days.from_now.change(hour: 19, min: 30), 17.days.from_now.change(hour: 19, min: 30) ] }
  let(:rehearsal_at) { 8.days.from_now.change(hour: 18) }

  def booking(time, type = "show")
    { "location_id" => location.id, "starts_at" => time.iso8601, "ends_at" => (time + 3.hours).iso8601, "event_type" => type }
  end

  def ticketing(list: true, cocoscout: nil, general_price: 20.0, general_seats: 60, tickets_url: nil)
    {
      "tiers" => [ { "name" => "General", "price" => general_price, "quantity" => general_seats },
                   { "name" => "VIP", "price" => 35.0 } ],
      "discounts" => [ { "code" => "friends", "amount" => 5, "amount_type" => "fixed",
                         "applies_to" => "specific", "tier_names" => [ "General" ] } ],
      "list_on_cocoscout" => list,
      "cocoscout" => (cocoscout || (list ? "setup_only" : "none")),
      "tickets_url" => tickets_url
    }.compact
  end

  def build_contract(list: true, cocoscout: nil, tickets_url: nil)
    create(:contract, organization: org, contractor_name: "Improvised Animorphs",
                      contract_start_date: rehearsal_at.to_date, contract_end_date: nights.last.to_date,
                      draft_data: {
                        "bookings" => nights.map { |t| booking(t) } + [ booking(rehearsal_at, "rehearsal") ],
                        "payments" => [],
                        "payment_structure" => "revenue_share",
                        "payment_config" => { "who_sells_tickets" => "org", "settlement_basis" => "revenue_share",
                                              "revenue_our_share" => 30, "revenue_settlement" => "per_event" },
                        "ticketing" => ticketing(list: list, cocoscout: cocoscout, tickets_url: tickets_url)
                      })
  end

  def setup_for(contract)
    ProductionTicketing.find_by!(production: contract.production)
  end

  def turn_on!(contract)
    setup = setup_for(contract)
    setup.update!(enabled: true)
    ProductionTicketingDates.sync!(setup)
    setup
  end

  def listings_for(contract)
    TicketListing.where(production: contract.production).joins(:show).order("shows.date_and_time").to_a
  end

  # Tim (2026-10-02): a contract sets up the production's ticketing, the way
  # a manager would, instead of making draft pages date by date.
  it "sets up the production's ticketing with the contract's prices, seats and codes, and picks the deal's nights" do
    contract = build_contract
    contract.activate!

    setup = setup_for(contract)
    expect(contract.production.reload.tickets_mode).to eq("cocoscout")
    expect(setup.attributes.slice("enabled", "event_matching")).to eq("enabled" => false, "event_matching" => "manual")
    expect(setup.ticket_tiers.map { |t| [ t.name, t.price_cents, t.quantity ] }).to eq([ [ "General", 2_000, 60 ], [ "VIP", 3_500, nil ] ])
    expect(setup.selected_shows.map(&:event_type)).to eq(%w[show show]) # never the rehearsal
    expect(TicketListing.count).to eq(0) # nothing on sale until it's turned on

    code = org.ticket_discount_codes.sole
    expect([ code.code, code.kind, code.amount_cents, code.production_id ]).to eq([ "FRIENDS", "fixed", 500, contract.production_id ])
    expect(code.ticket_tier_ids).to eq([ setup.ticket_tiers.find_by(name: "General").id ])

    turn_on!(contract)
    listings = listings_for(contract)
    expect(listings.map { |l| [ l.status, l.inherits_tiers ] }).to eq([ [ "on_sale", true ], [ "on_sale", true ] ])
    general_copy = listings.first.ticket_tiers.find_by(name: "General")
    expect(code.applies_to?(listings.first, general_copy)).to be(true)
    expect(code.applies_to?(listings.first, listings.first.ticket_tiers.find_by(name: "VIP"))).to be(false)
  end

  it "does nothing unless the contract asked to sell here and the org has ticketing" do
    contract = build_contract(list: false)
    contract.activate!
    expect(ProductionTicketing.count).to eq(0)
    expect(contract.production.reload.tickets_mode).to eq("elsewhere") # we sell, just not here

    contract.update_draft_step(:ticketing, ticketing(list: true))
    org.update!(comped_indefinitely: false)
    expect(described_class.for_contract(contract.reload)).to be_nil
    expect(ProductionTicketing.count).to eq(0)
  end

  # Tim, 2026-11-30: a contract never switches the box office on by itself.
  # With ticketing not enabled its nights aren't set up on CocoScout at all.
  it "leaves the box office closed, and sets nothing up, when ticketing isn't enabled" do
    TicketingProfile.for(org).update!(enabled: false)
    contract = build_contract(cocoscout: "on_sale")
    contract.activate!

    expect(TicketingProfile.for(org).reload.enabled?).to be(false)
    expect(ProductionTicketing.count).to eq(0)
    expect(TicketListing.count).to eq(0)
  end

  # The organization doesn't require tickets to be entered: the contract says
  # on CocoScout with none yet, and they're entered later in Ticketing.
  it "marks the production as sold on CocoScout when the contract has no ticket tiers yet" do
    contract = build_contract(cocoscout: "setup_only")
    contract.update_draft_step(:ticketing, { "tiers" => [], "discounts" => [], "cocoscout" => "setup_only", "list_on_cocoscout" => true })
    contract.activate!

    expect(contract.production.reload.tickets_mode).to eq("cocoscout")
    expect(ProductionTicketing.count).to eq(0)
    expect(TicketListing.count).to eq(0)
  end

  # Round 9 §3 (2026-10-06): "Put them on sale" means on sale when the contract takes effect.
  it "puts the nights on sale right away when asked, and stamps the dates with the contract" do
    contract = build_contract(cocoscout: "on_sale")
    contract.activate!

    setup = setup_for(contract)
    expect(setup.enabled).to be(true)
    listings = listings_for(contract)
    expect(listings.map(&:status)).to eq(%w[on_sale on_sale])
    expect(listings.map(&:contract_id).uniq).to eq([ contract.id ])
    expect(listings.map(&:on_sale_at).uniq).to eq([ nil ]) # right away
    expect(contract.production.reload.tickets_mode).to eq("cocoscout")
  end

  it "leaves a manager's own setup matching as it was" do
    contract = build_contract(cocoscout: "on_sale")
    production = create(:production, organization: org, production_type: "third_party", name: "Improvised Animorphs")
    contract.update!(production: production)
    setup = ProductionTicketing.for(production)
    setup.ticket_tiers.create!(name: "General", price_cents: 1_500, quantity: 40)
    setup.update!(event_matching: "all", enabled: true)

    expect(contract.activate!).to be(true)
    expect(setup.reload.event_matching).to eq("all")
    expect(listings_for(contract).size).to eq(2)
  end

  it "adds its nights to a hand-picked setup without dropping the manager's own picks" do
    contract = build_contract(cocoscout: "on_sale")
    production = create(:production, organization: org, production_type: "third_party", name: "Late Show")
    contract.update!(production: production)
    picked = production.shows.create!(date_and_time: 30.days.from_now.change(hour: 21), duration_minutes: 90, location: location)
    setup = ProductionTicketing.for(production)
    setup.update!(event_matching: "manual")
    setup.production_ticketing_shows.create!(show: picked)

    expect(contract.activate!).to be(true)
    expect(setup.reload.selected_shows).to include(picked)
    expect(setup.selected_shows.count).to eq(3)
  end

  it "points the production where they sell when they're the ones selling" do
    contract = build_contract(list: false)
    contract.update_draft_step(:payment_config, contract.draft_payment_config.merge("who_sells_tickets" => "contractor", "contractor_tickets_url" => "https://www.eventbrite.com/e/animorphs"))
    contract.activate!
    production = contract.production.reload
    expect(production.attributes.values_at("tickets_mode", "tickets_url")).to eq([ "elsewhere", "https://www.eventbrite.com/e/animorphs" ])
    expect(org.ticket_sources.pluck(:name)).to include("Eventbrite")
    expect(TicketLink.for(production.shows.first).site).to eq("Eventbrite")
  end

  it "follows an amendment without touching what buyers bought" do
    contract = build_contract
    contract.activate!
    turn_on!(contract)
    listing = listings_for(contract).first
    general = listing.ticket_tiers.find_by(name: "General")
    vip = listing.ticket_tiers.find_by(name: "VIP")
    order = create(:ticket_order, ticket_listing: listing, status: "paid")
    create_list(:ticket, 40, ticket_order: order, ticket_tier: general)
    create(:ticket, ticket_order: order, ticket_tier: vip)
    listing.ticket_discount_codes.create!(organization: org, code: "CAST", kind: "percent", percent: 50)

    amended = ticketing(general_price: 25.0, general_seats: 30)
    amended["tiers"] = amended["tiers"].reject { |t| t["name"] == "VIP" }
    amended["discounts"].first["amount"] = 8
    contract.apply_amendment!({ "ticketing" => amended })

    expect(setup_for(contract).ticket_tiers.map { |t| [ t.name, t.price_cents, t.quantity ] }).to eq([ [ "General", 2_500, 30 ] ])
    expect([ general.reload.price_cents, general.quantity ]).to eq([ 2_500, 60 ]) # the new price; seats never below the 40 sold
    expect(vip.reload.archived_at).to be_present                                 # sold, so kept for its buyer
    expect(org.ticket_discount_codes.find_by(code: "FRIENDS").amount_cents).to eq(800)
    expect(listing.ticket_discount_codes.find_by(code: "CAST")).to be_present     # the manager's own code stays
    expect(listings_for(contract).last.ticket_tiers.map(&:name)).to eq([ "General" ]) # unsold VIP just goes
  end

  it "drops a night that left the contract, but keeps one people bought for" do
    contract = build_contract
    contract.activate!
    turn_on!(contract)
    first, second = listings_for(contract)
    create(:ticket_order, ticket_listing: second, status: "paid")

    first.show.update!(canceled: true)
    second.show.update!(canceled: true)
    described_class.for_contract(contract)

    expect(TicketListing.exists?(first.id)).to be(false)
    expect(TicketListing.exists?(second.id)).to be(true)
  end
end
