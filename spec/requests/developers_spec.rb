# frozen_string_literal: true

require "rails_helper"

# cocoscout.com/developers: open to everyone (plan: ~/.claude/plans/cocoscout-api.md).
RSpec.describe "Developers pages", type: :request do
  it "shows every page without signing in" do
    [ developers_path, developers_mcp_path, developers_guides_path, developers_changelog_path ].each do |path|
      get path
      expect(response).to have_http_status(:ok), "#{path}: #{response.status}"
    end
  end

  it "shows every reference topic and resource, with the Pro bar" do
    (ApiReference::TOPICS.map { |t| t[:key] } + ApiReference.resources.map(&:key)).each do |topic|
      get developers_reference_path(topic: topic)
      expect(response).to have_http_status(:ok), "#{topic}: #{response.status}"
      expect(response.body).to include("This reference is open to everyone")
    end
  end

  it "shows every guide" do
    ApiReference::GUIDES.each do |guide|
      get developers_guide_path(guide[:slug])
      expect(response).to have_http_status(:ok), "#{guide[:slug]}: #{response.status}"
    end
  end

  it "routes every endpoint the reference describes" do
    host! "api.example.com"
    ApiReference.endpoints.each do |endpoint|
      path = "/v1" + endpoint.path.gsub("{id}", "1").gsub("{code}", "ABC123")
      process endpoint.method.downcase.to_sym, path
      # Without a key a real endpoint asks for one; a made-up path says there's no such endpoint.
      expect(JSON.parse(response.body).dig("error", "type")).to eq("missing_key"), "#{endpoint.method} #{path}: #{response.body}"
    end
  end

  it "serves the OpenAPI file and llms.txt" do
    get developers_openapi_path
    openapi = JSON.parse(response.body)
    expect(openapi["openapi"]).to eq("3.1.0")
    expect(openapi["paths"].keys).to include("/shows", "/checkouts", "/followers/{id}/unsubscribe")

    get developers_llms_path
    expect(response.body).to include("# CocoScout API", "POST /checkouts")
  end

  it "reserves the address" do
    production = build(:production, public_key: "developers")
    expect(production).not_to be_valid
  end

  it "is on the home page, For Producers, Pricing, and every footer, in words about tools" do
    { root_path => "Plays well with the rest of your setup", producers_path => "Built to work with everything else you use",
      pricing_path => "Claude, ChatGPT, and other tools that support MCP" }.each do |path, words|
      get path
      expect(response.body).to include(words), path
      expect(response.body).to include(developers_reference_path)
      expect(response.body).not_to match(/favorite AI|AI assistant/i)
    end
  end

  it "sends a reference address spelled the API's way (discount_codes) to its page" do
    get "/developers/reference/discount_codes"
    expect(response).to redirect_to("/developers/reference/discount-codes")
    expect(response).to have_http_status(:moved_permanently)
  end
end
