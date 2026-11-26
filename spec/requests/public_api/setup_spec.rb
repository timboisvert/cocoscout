# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Public API: setting up shows, refunds, and moves", type: :request do
  let(:org) { create(:organization, :pro, name: "The Basement") }
  let(:production) { create(:production, organization: org, name: "Late Night Sketch") }
  let(:location) { create(:location, organization: org, name: "The Basement") }
  let(:key_and_token) { api_key_for(org, access: "write") }
  let(:token) { key_and_token.last }

  it "makes a production and a date at a location" do
    api_post "/v1/productions", token: token, body: { name: "Improv Jam" }
    expect(response).to have_http_status(:created), response.body
    production_id = json["id"]

    api_post "/v1/shows", token: token, body: { production_id: production_id, starts_at: 5.days.from_now.change(hour: 20).iso8601, duration_minutes: 90, location_id: location.id }
    expect(response).to have_http_status(:created), response.body
    expect(json).to include("status" => "not_ticketed")
    expect(json.dig("venue", "name")).to eq("The Basement")
    expect(Show.find(json["id"]).duration_minutes).to eq(90)
  end

  it "won't put a show at another organization's location" do
    other_location = create(:location, organization: create(:organization))
    api_post "/v1/shows", token: token, body: { production_id: production.id, starts_at: 5.days.from_now.iso8601, location_id: other_location.id }
    expect(response).to have_http_status(:not_found)
  end

  it "cancels a date nobody bought for, and refuses one with orders" do
    show = create(:show, production: production, date_and_time: 4.days.from_now)
    api_post "/v1/shows/#{show.id}/cancel", token: token
    expect(json["status"]).to eq("canceled")

    sold_show = create(:show, production: production, date_and_time: 6.days.from_now)
    listing = TicketListing.create!(show: sold_show, status: "on_sale")
    tier = listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 10)
    Api::ElsewhereSale.record!(listing: listing, quantities: { tier.id => 1 }, buyer_name: "Sam", buyer_email: nil, api_key: key_and_token.first, email_tickets: false)
    api_post "/v1/shows/#{sold_show.id}/cancel", token: token
    expect(response).to have_http_status(:conflict)
    expect(json.dig("error", "message")).to include("Cancel it in CocoScout")
  end

  it "pauses sales and resumes them" do
    show = create(:show, production: production, date_and_time: 4.days.from_now)
    TicketListing.create!(show: show, status: "on_sale")
    api_post "/v1/shows/#{show.id}/ticketing", token: token, body: { status: "paused" }, method: :put
    expect(json["status"]).to eq("paused")
    api_post "/v1/shows/#{show.id}/ticketing", token: token, body: { status: "on_sale" }, method: :put
    expect(json["status"]).to eq("on_sale")
  end

  it "adds a ticket type to a date with its own prices" do
    show = create(:show, production: production, date_and_time: 4.days.from_now)
    listing = TicketListing.create!(show: show, status: "on_sale")
    api_post "/v1/ticket_types", token: token, body: { show_id: show.id, name: "Front row", price_cents: 3_000, quantity: 8 }
    expect(response).to have_http_status(:created), response.body
    expect(listing.ticket_tiers.reload.map(&:name)).to include("Front row")
    api_post "/v1/ticket_types/#{json['id']}", token: token, body: { price_cents: 3_500 }, method: :patch
    expect(json["price_cents"]).to eq(3_500)
  end

  it "says an order paid elsewhere has nothing to refund through CocoScout" do
    show = create(:show, production: production, date_and_time: 4.days.from_now)
    listing = TicketListing.create!(show: show, status: "on_sale")
    tier = listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 10)
    order = Api::ElsewhereSale.record!(listing: listing, quantities: { tier.id => 1 }, buyer_name: "Sam", buyer_email: nil, api_key: key_and_token.first, email_tickets: false)
    api_get "/v1/orders/#{order.id}/refund_quote", token: token
    expect(json.dig("error", "type")).to eq("not_refundable_here")
  end

  it "keeps a test key's moves to a description" do
    _key, test_token = api_key_for(org, access: "write", mode: "test")
    first = create(:show, production: production, date_and_time: 4.days.from_now)
    second = create(:show, production: production, date_and_time: 8.days.from_now)
    listing = TicketListing.create!(show: first, status: "on_sale")
    TicketListing.create!(show: second, status: "on_sale")
    tier = listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 10)
    order = Api::ElsewhereSale.record!(listing: listing, quantities: { tier.id => 1 }, buyer_name: "Sam", buyer_email: nil, api_key: key_and_token.first, email_tickets: false)
    api_post "/v1/orders/#{order.id}/move", token: test_token, body: { show_id: second.id }
    expect(json).to include("test" => true, "would_move_to" => second.id, "moved" => false)
  end
end
