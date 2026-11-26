# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Public API reads", type: :request do
  let(:org) { create(:organization, :pro, name: "The Basement") }
  let(:production) { create(:production, organization: org, name: "Late Night Sketch") }
  let(:show) { create(:show, production: production, date_and_time: 3.days.from_now.change(hour: 20)) }
  let(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60) }
  let(:token) { api_key_for(org).last }

  it "needs a key" do
    host! "api.example.com"
    get "/v1/shows"
    expect(response).to have_http_status(:unauthorized)
    expect(json.dig("error", "type")).to eq("missing_key")
  end

  it "refuses a key the organization revoked" do
    key, token = api_key_for(org)
    key.revoke!
    api_get "/v1/shows", token: token
    expect(json.dig("error", "type")).to eq("bad_key")
  end

  it "pauses keys when the organization isn't on Pro" do
    org.update!(comped_indefinitely: false)
    api_get "/v1/shows", token: token
    expect(response).to have_http_status(:forbidden)
    expect(json.dig("error", "message")).to include("The Basement isn't on Pro")
  end

  it "lists upcoming shows with what's on sale" do
    api_get "/v1/shows", token: token
    expect(response).to have_http_status(:ok)
    data = json["data"]
    expect(data.size).to eq(1)
    expect(data.first).to include("id" => show.id, "status" => "on_sale", "seats_left" => 60)
    expect(data.first["production"]).to eq("id" => production.id, "name" => "Late Night Sketch")
    expect(data.first["ticket_types"].first).to include("name" => "General", "price_cents" => 2_000, "seats_left" => 60)
    expect(data.first["ticket_types"].first["all_in_cents"]).to be >= 2_000
    expect(json["has_more"]).to be(false)
  end

  it "pages with a cursor" do
    3.times { |i| create(:show, production: production, date_and_time: (5 + i).days.from_now) }
    api_get "/v1/shows", token: token, params: { limit: 2 }
    expect(json["data"].size).to eq(2)
    expect(json["has_more"]).to be(true)
    api_get "/v1/shows", token: token, params: { limit: 2, after: json["next"] }
    expect(json["data"].size).to eq(2)
    expect(json["has_more"]).to be(false)
  end

  it "never shows another organization's things" do
    other = create(:organization, :pro)
    other_show = create(:show, production: create(:production, organization: other))
    api_get "/v1/shows/#{other_show.id}", token: token
    expect(response).to have_http_status(:not_found)
    api_get "/v1/productions", token: token
    expect(json["data"].map { |p| p["id"] }).to eq([ production.id ])
  end

  it "gives a show's sales" do
    api_get "/v1/shows/#{show.id}/sales", token: token
    expect(json).to include("show_id" => show.id, "ticketed" => true, "sold" => 0, "capacity" => 60)
  end

  it "describes the organization and the key" do
    api_get "/v1/organization", token: token
    expect(json).to include("name" => "The Basement", "pro" => true)
    expect(json["key"]).to include("access" => "read", "mode" => "live")
  end

  it "answers an unknown path in the API's own words" do
    api_get "/v1/nope", token: token
    expect(response).to have_http_status(:not_found)
    expect(json.dig("error", "type")).to eq("no_such_endpoint")
  end

  it "logs each call for the key's page" do
    key, token = api_key_for(org)
    expect { api_get "/v1/organization", token: token }.to change { key.api_requests.count }.by(1)
  end

  it "lists orders, tickets, courses, lists, and followers without error" do
    %w[/v1/orders /v1/tickets /v1/courses /v1/mailing_lists /v1/followers /v1/passes /v1/products /v1/discount_codes /v1/locations].each do |path|
      api_get path, token: token
      expect(response).to have_http_status(:ok), "#{path}: #{response.body}"
      expect(json).to have_key("data")
    end
  end

  it "keeps a read-only key from writing" do
    api_post "/v1/comps", token: token, body: { show_id: show.id }
    expect(response).to have_http_status(:forbidden)
    expect(json.dig("error", "type")).to eq("read_only_key")
  end

  it "lists every date with from=all, past ones too" do
    create(:show, production: production, date_and_time: 20.days.ago.change(hour: 12))
    api_get "/v1/shows?from=all&event_type=all", token: token
    expect(response).to have_http_status(:ok), response.body
    expect(json["data"].map { |row| row["starts_at"] }).to include(a_string_starting_with(20.days.ago.to_date.iso8601))
  end
end
