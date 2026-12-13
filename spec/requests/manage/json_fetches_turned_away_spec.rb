# frozen_string_literal: true

require "rails_helper"

# A page's JSON fetch that isn't allowed through gets a 403, not a redirect
# to Home that it would follow and ask for as JSON, and Home asked for as
# JSON is a 406, never a 500 (Sentry 4963fb53, 2026-12-13: MissingTemplate
# manage/manage/home with formats [:json]).
RSpec.describe "JSON fetches turned away in production mode", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, email_address: "owner@sg.example", password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:production) { create(:production, organization: org, name: "Boylesque") }
  let(:producer) { create(:user, email_address: "producer@sg.example", password: password) }
  let(:json) { { "Accept" => "application/json" } }

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    create(:organization_role, user: producer, organization: org, company_role: "member")
    ProductionPermission.create!(user: producer, production: production, role: "manager")
    post handle_signin_path, params: { email_address: producer.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  it "answers a JSON fetch a section turns away with a 403 and leaves no notice for the next page" do
    get manage_ticketing_path, headers: json
    expect(response).to have_http_status(:forbidden)
    expect(flash[:notice]).to be_nil

    get manage_ticketing_path
    expect(response).to redirect_to(manage_path)
    expect(flash[:notice]).to eq("That part of CocoScout is for your organization's managers.")
  end

  it "answers Home asked for as JSON with a 406, and draws it as a page otherwise" do
    get manage_path, headers: json
    expect(response).to have_http_status(:not_acceptable)

    get manage_path
    expect(response).to have_http_status(:ok)
  end
end
