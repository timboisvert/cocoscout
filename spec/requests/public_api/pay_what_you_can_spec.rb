# frozen_string_literal: true

require "rails_helper"

# Pay what you can through the API and the MCP tools (Tim, 2026-12-19):
# a type says how it's priced and what buyers choose from, a checkout may
# carry the amount, a sale made elsewhere must say what was paid, and
# ticketing can be set up Pay what you can with a minimum.
RSpec.describe "Public API: Pay what you can", type: :request do
  let(:org) { create(:organization, :pro, name: "The Basement") }
  let(:production) { create(:production, organization: org, name: "Late Night Sketch") }
  let(:show) { create(:show, production: production, date_and_time: 3.days.from_now.change(hour: 20)) }
  let(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:tier) { listing.ticket_tiers.create!(name: "Pay what you can", pricing: "pay_what_you_can", price_cents: 500, quantity: 40) }
  let(:token) { api_key_for(org, access: "write").last }

  before { TicketingProfile.for(org).update!(enabled: true, pwyc_enabled: true) }

  it "describes the ticket type, with its minimum and the amounts offered" do
    api_get "/v1/shows/#{show.id}", token: token
    type = json["ticket_types"].sole
    expect(type).to include("pricing" => "pay_what_you_can", "price_cents" => 500,
                            "pay_what_you_can" => { "minimum_cents" => 500, "amounts_cents" => [ 1_000, 2_000, 3_000 ], "another_amount" => true })
  end

  it "holds a checkout at the amount given, or asks the buyer when none is" do
    api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: tier.id, quantity: 2, amount_cents: 1_500 } ] }
    expect(response).to have_http_status(:created), response.body
    expect(json).to include("amount_to_choose" => false)
    expect(TicketOrder.find(json["id"]).tickets.pluck(:price_cents)).to eq([ 1_500, 1_500 ])

    api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: tier.id, quantity: 1 } ] }
    expect(json).to include("amount_to_choose" => true)

    api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: tier.id, quantity: 1, amount_cents: 300 } ] }
    expect(json.dig("error", "message")).to eq("Enter an amount of at least $5.00.")
  end

  it "records a sale made elsewhere only with what was paid" do
    api_post "/v1/orders", token: token, body: { paid: "elsewhere", show_id: show.id, tickets: [ { ticket_type_id: tier.id, quantity: 2 } ] }
    expect(json.dig("error", "message")).to include("needs price_cents")

    api_post "/v1/orders", token: token, body: { paid: "elsewhere", show_id: show.id, email_tickets: false,
                                                 tickets: [ { ticket_type_id: tier.id, quantity: 2, price_cents: 1_200 } ] }
    expect(response).to have_http_status(:created), response.body
    expect(json["tickets"].map { |t| [ t["price_cents"], t["pricing"] ] }).to eq([ [ 1_200, "pay_what_you_can" ] ] * 2)
  end

  it "sets up a production Pay what you can, and refuses a minimum under $1.00" do
    other = create(:production, organization: org, name: "Improv Jam")
    api_post "/v1/productions/#{other.id}/ticketing", token: token, method: :put,
                                                       body: { ticket_types: [ { pricing: "pay_what_you_can", minimum_cents: 50 } ] }
    expect(json.dig("error", "type")).to eq("invalid_minimum")

    api_post "/v1/productions/#{other.id}/ticketing", token: token, method: :put,
                                                       body: { ticket_types: [ { pricing: "pay_what_you_can", minimum_cents: 800, quantity: 30 } ] }
    expect(response).to have_http_status(:ok), response.body
    live = other.reload.production_ticketing.ticket_tiers.active.to_a
    expect(live.map { |t| [ t.name, t.pricing, t.price_cents, t.quantity ] }).to eq([ [ "Pay what you can", "pay_what_you_can", 800, 30 ] ])
  end

  it "prices a production Pay what you can from POST /v1/ticket_types, and keeps a type's pricing on PATCH" do
    setup = ProductionTicketing.create!(production: production, organization: org, enabled: true)
    general = setup.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60, position: 0)

    api_post "/v1/ticket_types", token: token, body: { production_id: production.id, pricing: "pay_what_you_can", minimum_cents: 1_000 }
    expect(response).to have_http_status(:created), response.body
    expect(json).to include("pricing" => "pay_what_you_can", "minimum_cents" => 1_000)
    expect(general.reload.put_away).to be(true)

    api_post "/v1/ticket_types/#{json['id']}", token: token, method: :patch, body: { pricing: "fixed" }
    expect(json.dig("error", "type")).to eq("pricing_is_the_ways")
  end

  it "gives the MCP tools the words and the average paid" do
    order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "2" }, amount_cents: 2_000)
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_#{order.id}", charge_id: "ch_#{order.id}")
    _key, connection = ApiKey.issue!(organization: org, name: "Claude", access: "write", kind: "connection")
    rpc = lambda do |name, arguments|
      host! "mcp.example.com"
      post "/", params: { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: name, arguments: arguments } }.to_json,
                headers: { "Authorization" => "Bearer #{connection}", "Content-Type" => "application/json" }
      JSON.parse(response.body)["result"]["structuredContent"]
    end

    on_sale = rpc.call("whats_on_sale", {})
    expect(on_sale["shows"].sole["ticket_types"].sole).to include("price" => "Pay what you can, from $5.00")

    link = rpc.call("checkout_link", { show_id: show.id, tickets: [ { ticket_type_id: tier.id, quantity: 1 } ] })
    expect(link).to include("amount_to_choose" => true)

    sales = rpc.call("how_is_it_selling", { show_id: show.id })
    expect(sales["ticket_types"].sole).to include("pricing" => "pay_what_you_can", "average_paid_cents" => 2_000)
  end

  it "leaves a production at its fixed prices when POST /v1/ticket_types is refused" do
    setup = ProductionTicketing.create!(production: production, organization: org, enabled: true)
    general = setup.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60, position: 0)

    api_post "/v1/ticket_types", token: token, body: { production_id: production.id, pricing: "pay_what_you_can", minimum_cents: 50 }
    expect(json.dig("error", "type")).to eq("invalid_minimum")
    expect(general.reload.put_away).to be(false)
    expect(setup.ticket_tiers.active.pay_what_you_can).to be_empty
  end

  it "says how a production's types are priced, with what buyers choose from" do
    setup = ProductionTicketing.create!(production: production, organization: org, enabled: true)
    setup.ticket_tiers.create!(name: "Pay what you can", pricing: "pay_what_you_can", price_cents: 800, quantity: 30, position: 0)

    api_get "/v1/productions/#{production.id}/ticketing", token: token
    type = json["ticket_types"].sole
    expect(type).to include("pricing" => "pay_what_you_can", "minimum_cents" => 800)
    expect(type["pay_what_you_can"]).to include("minimum_cents" => 800, "amounts_cents" => [ 1_000, 2_000, 3_000 ])
  end
end
