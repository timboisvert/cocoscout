# frozen_string_literal: true

require "rails_helper"

# A production whose dates follow a contract another organization wrote
# (Tim, 2026-12-06): a date added to it is the contractor's own and the
# wizard says so; a contract's date keeps only its casting and notes for
# the contractor to change; and the show has one set of images and
# details, shown on both sides and added from the contractor's side.
RSpec.describe "A production that follows a contract", type: :request do
  let(:password) { "Password123!" }
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, name: "Dan Feltey").tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "Dan Feltey") }
  let!(:theirs) { create(:production, organization: venue, production_type: "third_party", name: "A Random Memory", tagline: "Magic worth remembering") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: theirs, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let!(:location) { create(:location, organization: venue) }
  let(:night) { 5.weeks.from_now.in_time_zone(venue.time_zone).change(hour: 21, min: 0) }
  let!(:rental) { create(:space_rental, contract: contract, location: location, starts_at: night, ends_at: night + 2.hours) }
  let!(:contract_show) { theirs.shows.create!(date_and_time: night, duration_minutes: 120, location: location, space_rental: rental) }

  before do
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_welcome_path
  end

  let(:mine) { Organization.find_by!(owner: user) }
  let(:production) { ContractConnection.connected.find_by!(contract: contract, linked_organization: mine).linked_production }
  let(:date) { production.shows.find_by!(linked_show_id: contract_show.id) }

  it "says in the add-a-date wizard that the date is their own, and how to change the contract's" do
    get manage_shows_wizard_path(production)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("data-own-date-note", "This adds a date of your own to A Random Memory.", "Request a date change", my_ask_contract_date_path(contract))

    own = create(:production, organization: mine, name: "Something Else")
    get manage_shows_wizard_path(own)
    expect(response.body).not_to include("data-own-date-note")
  end

  it "shows a contract date's type, name, and words, and saves only its notes" do
    get manage_edit_show_path(production, date)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("data-contract-date-details", "so these come from your contract", "data-shared-assets")
    expect(response.body).not_to include(%(name="show[event_type]"), %(name="show[secondary_name]"))

    patch manage_show_path(production, date), params: { show: { notes: "Bring your own water.", secondary_name: "Renamed", event_type: "rehearsal", tagline: "Mine" } }
    expect(date.reload).to have_attributes(notes: "Bring your own water.", event_type: contract_show.event_type.presence || "show", secondary_name: nil, tagline: nil)
  end

  it "has one set of images and details: read through to their production, added from the contract's page" do
    expect(production.art_lender).to eq(theirs)
    expect(theirs.art_lender).to be_nil

    # Their production's Visual Assets is the shared set, not a set of its own.
    get edit_manage_production_path(production)
    expect(response.body).to include(%(data-shared-assets="#{contract.id}"), "Images and details, shared with Stars and Garters", my_contract_assets_path(contract))

    # The page opens with no request from the other organization.
    expect(AssetRequest.current_for(theirs)).to be_nil
    get my_contract_assets_path(contract)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Copy the link")

    # What is missing can be added: a description, which both sides then read.
    description = ProductionAssets.new(theirs).specs.find { |spec| spec.builtin == "description" }
    patch my_contract_assets_text_path(contract, spec_id: description.id), params: { text: "An intimate magic show." }, as: :json
    expect(response).to have_http_status(:ok)
    expect(theirs.reload.description.to_plain_text).to include("An intimate magic show.")
    get manage_production_path(production)
    expect(response.body).to include("An intimate magic show.")

    # What the other organization already has isn't replaced without its say.
    tagline = ProductionAssets.new(theirs).specs.find { |spec| spec.builtin == "tagline" }
    patch my_contract_assets_text_path(contract, spec_id: tagline.id), params: { text: "A different line" }, as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(theirs.reload.tagline).to eq("Magic worth remembering")

    # With a request that lets them replace, they can.
    theirs.asset_requests.create!(created_by: owner, allow_replace: true)
    patch my_contract_assets_text_path(contract, spec_id: tagline.id), params: { text: "A different line" }, as: :json
    expect(response).to have_http_status(:ok)
    expect(theirs.reload.tagline).to eq("A different line")
  end

  it "keeps the contract's page pointing at the shared set" do
    get manage_contract_with_you_path(contract)
    expect(response.body).to include(%(data-contract-assets="#{contract.id}"), "Images and details, shared with Stars and Garters")
  end
end
