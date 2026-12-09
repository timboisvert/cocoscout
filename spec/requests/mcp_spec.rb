# frozen_string_literal: true

require "rails_helper"

# CocoScout's MCP server and the sign-in tools use to reach it
# (plan: ~/.claude/plans/cocoscout-api.md).
RSpec.describe "MCP server", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "The Basement") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org, name: "Late Night Sketch") }
  let(:show) { create(:show, production: production, date_and_time: 3.days.from_now.change(hour: 20)) }
  let!(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60) }

  def rpc(method, params = {}, token:, id: 1)
    host! "mcp.example.com"
    post "/", params: { jsonrpc: "2.0", id: id, method: method, params: params }.to_json,
              headers: { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" }
    JSON.parse(response.body)
  end

  it "sends a tool without a key to the sign-in" do
    host! "mcp.example.com"
    post "/", params: { jsonrpc: "2.0", id: 1, method: "initialize" }.to_json, headers: { "Content-Type" => "application/json" }
    expect(response).to have_http_status(:unauthorized)
    expect(response.headers["WWW-Authenticate"]).to include("resource_metadata=")

    get "/.well-known/oauth-protected-resource"
    expect(JSON.parse(response.body)["authorization_servers"]).to eq([ "http://example.com" ])
  end

  it "initializes and lists only reading tools for a read-only connection" do
    _key, token = ApiKey.issue!(organization: org, name: "Claude", access: "read", kind: "connection")
    result = rpc("initialize", { protocolVersion: "2025-06-18" }, token: token)["result"]
    expect(result).to include("protocolVersion" => "2025-06-18")
    expect(result["instructions"]).to include("The Basement")
    names = rpc("tools/list", token: token)["result"]["tools"].map { |t| t["name"] }
    expect(names).to include("whats_on_sale", "how_is_it_selling", "guest_list")
    expect(names).not_to include("issue_comps", "checkout_link")
  end

  it "answers what's on sale from the API" do
    _key, token = ApiKey.issue!(organization: org, name: "Claude", access: "read", kind: "connection")
    result = rpc("tools/call", { name: "whats_on_sale", arguments: {} }, token: token)["result"]
    expect(result["isError"]).to be(false)
    show_row = result["structuredContent"]["shows"].first
    expect(show_row).to include("id" => show.id)
    expect(show_row["ticket_types"].first).to include("name" => "General", "seats_left" => 60)
  end

  it "makes a checkout link with a read-and-write connection, and logs the call" do
    TicketingProfile.for(org).update!(enabled: true)
    key, token = ApiKey.issue!(organization: org, name: "Claude", access: "write", kind: "connection")
    result = rpc("tools/call", { name: "checkout_link", arguments: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 2 } ] } }, token: token)["result"]
    expect(result["isError"]).to be(false), result.inspect
    expect(result["structuredContent"]["checkout_url"]).to include("/tickets/checkout/")
    expect(key.api_requests.last.path).to eq("/v1/checkouts")
    expect(key.reload.last_used_at).to be_present
  end

  it "reports a tool's refusal as an error the tool can read" do
    _key, token = ApiKey.issue!(organization: org, name: "Claude", access: "write", kind: "connection")
    result = rpc("tools/call", { name: "checkout_link", arguments: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 99 } ] } }, token: token)["result"]
    expect(result["isError"]).to be(true)
  end

  describe "signing in" do
    let(:verifier) { SecureRandom.urlsafe_base64(48) }
    let(:challenge) { Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(verifier), padding: false) }

    it "tells a manager whose organizations aren't on Pro, and offers no Connect" do
      free_user = create(:user, password: password)
      free_org = create(:organization, owner: free_user, name: "Free Basement")
      create(:organization_role, :manager, user: free_user, organization: free_org)
      client = OauthClient.create!(name: "Claude", redirect_uris: [ "https://claude.ai/api/mcp/auth_callback" ])
      post handle_signin_path, params: { email_address: free_user.email_address, password: password }
      get "/oauth/authorize", params: { client_id: client.uid, redirect_uri: "https://claude.ai/api/mcp/auth_callback", response_type: "code",
                                        code_challenge: challenge, code_challenge_method: "S256", state: "xyz" }
      expect(response.body).to include("None of yours are on Pro yet")
      expect(response.body).not_to include("Free Basement")
      expect(Nokogiri::HTML(response.body).css("button[name='decision'][value='allow']")).to be_empty
    end

    it "registers a tool, asks the manager, and trades the code for tokens" do
      host! "example.com"
      get "/.well-known/oauth-authorization-server"
      expect(JSON.parse(response.body)).to include("token_endpoint" => "http://example.com/oauth/token", "code_challenge_methods_supported" => [ "S256" ])

      post "/oauth/register", params: { client_name: "Claude", redirect_uris: [ "https://claude.ai/api/mcp/auth_callback" ] }.to_json,
                              headers: { "Content-Type" => "application/json" }
      client_id = JSON.parse(response.body)["client_id"]

      post handle_signin_path, params: { email_address: owner.email_address, password: password }
      authorize = { client_id: client_id, redirect_uri: "https://claude.ai/api/mcp/auth_callback", response_type: "code",
                    code_challenge: challenge, code_challenge_method: "S256", state: "xyz" }
      get "/oauth/authorize", params: authorize
      expect(response.body).to include("Connect Claude", "The Basement")
      # Connect leaves for the tool's own site, so the form is a full page
      # load (Turbo's fetch can't follow that redirect), and the page has no
      # My sidebar around it.
      page = Nokogiri::HTML(response.body)
      expect(page.css("form[action='/oauth/authorize']").map { |f| f["data-turbo"] }.uniq).to eq([ "false" ])
      expect(response.body).not_to include("My Tasks")

      post "/oauth/authorize", params: authorize.merge(decision: "allow", organization_id: org.id, access: "write")
      location = URI.parse(response.location)
      query = Rack::Utils.parse_query(location.query)
      expect(query["state"]).to eq("xyz")

      post "/oauth/token", params: { grant_type: "authorization_code", code: query["code"], client_id: client_id,
                                     redirect_uri: "https://claude.ai/api/mcp/auth_callback", code_verifier: verifier }
      tokens = JSON.parse(response.body)
      expect(tokens).to include("token_type" => "Bearer", "scope" => "write")
      connection = org.api_keys.connections.last
      expect(connection).to have_attributes(name: "Claude", access: "write", created_by_user: owner)

      result = rpc("tools/list", token: tokens["access_token"])["result"]
      expect(result["tools"].map { |t| t["name"] }).to include("issue_comps")

      host! "example.com"
      post "/oauth/token", params: { grant_type: "refresh_token", refresh_token: tokens["refresh_token"], client_id: client_id }
      expect(JSON.parse(response.body)["access_token"]).not_to eq(tokens["access_token"])
    end

    it "refuses a verifier that doesn't match" do
      client = OauthClient.create!(name: "Claude", redirect_uris: [ "https://claude.ai/cb" ])
      _grant, code = OauthGrant.start!(client: client, user: owner, organization: org, access: "read", code_challenge: challenge, redirect_uri: "https://claude.ai/cb")
      host! "example.com"
      post "/oauth/token", params: { grant_type: "authorization_code", code: code, client_id: client.uid, redirect_uri: "https://claude.ai/cb", code_verifier: "wrong" }
      expect(JSON.parse(response.body)["error"]).to eq("invalid_grant")
    end
  end
  it "lets tools that run in a web page reach the sign-in's machine endpoints and the server" do
    process :options, "/oauth/token", headers: { "Origin" => "http://127.0.0.1:6274", "Access-Control-Request-Method" => "POST" }
    expect(response).to have_http_status(:no_content)
    expect(response.headers["access-control-allow-origin"]).to eq("*")

    get "/.well-known/oauth-authorization-server"
    expect(response.headers["access-control-allow-origin"]).to eq("*")

    get "/oauth/authorize"
    expect(response.headers["access-control-allow-origin"]).to be_nil
  end

  it "names the API's host on its calls into the API, which the host check requires" do
    org = create(:organization, :pro)
    key, = ApiKey.issue!(organization: org, name: "Claude", access: "read", kind: "connection")
    seen = nil
    allow(Rails.application).to receive(:call).and_wrap_original do |original, env|
      seen = env["HTTP_HOST"]
      original.call(env)
    end
    Mcp::Tools.call(key, "productions_and_places", {}, host: "mcp.cocoscout.com")
    expect(seen).to eq("api.cocoscout.com")
  end
end
