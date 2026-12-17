# frozen_string_literal: true

require "rails_helper"

# Decisions in the V1.1 plan's §0a and the leftovers of its §6, checked end
# to end (2026-10-21).
RSpec.describe "V1.1 decisions", type: :request do
  let(:password) { "Password123!" }
  let(:app_ua) { "CocoScout/1.1 (12; nav 2) Mozilla/5.0 (iPhone) Hotwire Native iOS; Turbo Native iOS" }

  it "never pitches producing in the apps: Start producing is website-only" do
    performer = create(:user, password: password)
    create(:person, user: performer).tap { |p| performer.update!(default_person: p) }
    post handle_signin_path, params: { email_address: performer.email_address, password: password }
    get my_dashboard_path
    expect(response.body).to include("Start producing")
    get my_dashboard_path, headers: { "User-Agent" => app_ua }
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Start producing")
  end

  it "keeps billing and the marketing pages out of the app, and superadmin in it (Tim, 2026-11-14)" do
    rules = JSON.parse(Rails.root.join("public/hotwire-native/nav-2/path-configuration.json").read)["rules"]
    safari = rules.find { |r| r.dig("properties", "open_in") == "safari" }
    expect(safari["patterns"]).to include("^/manage/billing", "^/pricing", "^/for-producers")
    expect(safari["patterns"]).not_to include("^/superadmin")
  end

  it "drags a picture's card by touch from the grip only" do
    js = Rails.root.join("app/javascript/controllers/role_order_controller.js").read
    expect(js).to include("if (this.touchMoved) this.saveOrder()")
  end
end
