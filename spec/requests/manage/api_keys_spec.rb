# frozen_string_literal: true

require "rails_helper"

# Organization settings → Integrations → Connected tools and the API
# (plan: ~/.claude/plans/cocoscout-api.md).
RSpec.describe "Manage::ApiKeys", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "The Basement") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "creates a key and shows it once" do
    post manage_organization_api_keys_path(org), params: { api_key: { name: "Our website", access: "write", mode: "live" } }
    expect(response).to redirect_to(section_manage_organization_path(org, section: "integrations"))
    follow_redirect!
    key = org.api_keys.last
    expect(key).to have_attributes(name: "Our website", access: "write", mode: "live", created_by_user: owner)
    expect(response.body).to include("Your new key", "cs_live_")

    get section_manage_organization_path(org, section: "integrations")
    expect(response.body).to include("Our website", key.masked_token)
    expect(response.body).not_to include("Your new key")
  end

  it "shows a key's page and revokes it" do
    key, token = ApiKey.issue!(organization: org, name: "Sales spreadsheet", access: "read", created_by: owner)
    get manage_organization_api_key_path(org, key_id: key.id)
    expect(response.body).to include("Sales spreadsheet", "Recent calls", "Revoke")

    delete manage_organization_api_key_path(org, key_id: key.id)
    expect(key.reload).to be_revoked
    expect(ApiKey.authenticate(token)).to be_nil
  end

  it "offers Pro to a free organization instead of keys" do
    org.update!(comped_indefinitely: false)
    get section_manage_organization_path(org, section: "integrations")
    expect(response.body).to include("Connect The Basement to the rest of your tools", "Go Pro")
    post manage_organization_api_keys_path(org), params: { api_key: { name: "Nope" } }
    expect(org.api_keys.count).to eq(0)
  end

  it "adds, tests, turns off, and removes a webhook" do
    post manage_organization_webhooks_path(org), params: { webhook_endpoint: { url: "https://example.com/hooks", events: [ "order.paid" ] } }
    endpoint = org.webhook_endpoints.last
    expect(endpoint.events).to eq([ "order.paid" ])
    get manage_organization_webhooks_path(org)
    expect(response.body).to include("https://example.com/hooks", "Signing secret")

    post manage_test_organization_webhook_path(org, endpoint_id: endpoint.id)
    expect(endpoint.webhook_deliveries.last.event).to eq("ping")

    patch manage_organization_webhook_path(org, endpoint_id: endpoint.id), params: { enabled: "0" }
    expect(endpoint.reload).to be_disabled
    delete manage_organization_webhook_path(org, endpoint_id: endpoint.id)
    expect(org.webhook_endpoints.count).to eq(0)
  end

  it "keeps another organization's keys out of reach" do
    other = create(:organization, :pro)
    key, = ApiKey.issue!(organization: other, name: "Theirs", access: "read")
    get manage_organization_api_key_path(org, key_id: key.id)
    expect(response).to have_http_status(:not_found)
  end
end
