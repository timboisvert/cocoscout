# frozen_string_literal: true

require "rails_helper"

# Someone who runs an organization and has contracts that live nowhere yet
# gets one page with every one of them and one button, not the four connect
# steps once per contract (the audit, 2026-12-04: DK was walked through them
# twice, back to back).
RSpec.describe "Placing unplaced contracts on one page", type: :request do
  let(:password) { "Password123!" }
  let!(:venue) { create(:organization, :pro, name: "Stars and Garters") }
  let!(:runs) { create(:user, password: password) }
  let!(:runs_person) { create(:person, user: runs, name: "Dana Kline").tap { |p| runs.update!(default_person: p) } }
  let!(:theirs) { create(:organization, :pro, owner: runs, name: "DK", started_sections: []) }
  let!(:role) { create(:organization_role, :manager, user: runs, organization: theirs) }
  let!(:contractor) { create(:contractor, organization: venue, person: runs_person, name: "DK") }
  let!(:location) { create(:location, organization: venue) }

  def contract_for(show_name, night)
    production = create(:production, organization: venue, production_type: "third_party", name: show_name)
    contract = create(:contract, :active, organization: venue, production: production, contractor: contractor, contractor_name: contractor.name)
    rental = create(:space_rental, contract: contract, location: location, starts_at: night, ends_at: night + 2.hours)
    production.shows.create!(date_and_time: night, duration_minutes: 120, location: location, space_rental: rental)
    contract.update_columns(connect_offered_at: nil)
    contract
  end

  let(:soon) { 3.weeks.from_now.in_time_zone(venue.time_zone).change(hour: 20, min: 0) }
  let!(:first) { contract_for("Workshop Mic", soon) }
  let!(:second) { contract_for("Late Show", soon + 1.week) }

  def sign_in
    post handle_signin_path, params: { email_address: runs.email_address, password: password }
  end

  it "opens at sign-in, once, listing every contract and where each would go" do
    sign_in
    expect(response).to redirect_to(my_place_contracts_path)
    follow_redirect!

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Put your contracts in DK", "Stars and Garters has 2 contracts with you", "Workshop Mic", "Late Show", "Put them in DK")
    expect(response.body).to include("Its dates go in a new production, Workshop Mic.")
    expect(response.body).not_to include("unlink")
    expect([ first, second ].map { |contract| contract.reload.connect_offered_at }).to all(be_present)

    get signout_path
    sign_in
    expect(response).not_to redirect_to(my_place_contracts_path)
  end

  it "places them all with one press, each in its own production, and lands in the organization's Contracts" do
    sign_in
    expect { post my_place_contracts_path, params: { organization_id: theirs.id } }.to change(ContractConnection.connected, :count).by(2)

    expect(response).to redirect_to(manage_contracts_with_you_path)
    expect(flash[:notice]).to eq("Your contracts with Stars and Garters are now in DK.")
    expect(theirs.productions.pluck(:name)).to contain_exactly("Workshop Mic", "Late Show")
    expect(ContractLanding.unplaced_contracts_for(runs)).to be_empty

    get my_place_contracts_path
    expect(response).to redirect_to(manage_contracts_with_you_path).or redirect_to(my_contracts_path)
  end

  it "uses their production of the same name when it has no shows of its own" do
    mine = create(:production, organization: theirs, name: "Workshop Mic")
    sign_in
    get my_place_contracts_path
    expect(response.body).to include("Its dates go in your production Workshop Mic.")

    post my_place_contracts_path, params: { organization_id: theirs.id }
    expect(first.connections.connected.sole.linked_production).to eq(mine)
  end

  it "leaves a contract whose dates meet shows the production already has to the steps that line them up" do
    mine = create(:production, organization: theirs, name: "Workshop Mic")
    create(:show, production: mine, date_and_time: soon)
    sign_in
    get my_place_contracts_path
    expect(response.body).to include("Line up the dates", "/my/contracts/#{first.id}/connect/dates")

    expect { post my_place_contracts_path, params: { organization_id: theirs.id } }.to change(ContractConnection.connected, :count).by(1)
    expect(first.connections.live).to be_empty
    expect(second.connections.connected).to exist
  end

  it "spots dates made by hand under another name, of another kind, and sends that contract to the line-up too" do
    mine = create(:production, organization: theirs, name: "Workshop Night")
    create(:show, production: mine, event_type: "open_mic", date_and_time: soon)
    sign_in
    get my_place_contracts_path
    expect(response.body).to include("Your production Workshop Night already has dates of its own that meet this contract")

    expect { post my_place_contracts_path, params: { organization_id: theirs.id } }.to change(ContractConnection.connected, :count).by(1)
    expect(first.connections.live).to be_empty
  end

  it "puts the offers away on Not now" do
    sign_in
    patch my_place_contracts_not_now_path
    expect([ first, second ].map { |contract| contract.reload.connect_offer_dismissed_at }).to all(be_present)
    expect(ContractConnection.count).to eq(0)
  end

  it "says it in one line on the organization's Home, however many contracts there are" do
    create(:show, production: create(:production, organization: theirs, name: "Open Mic"), date_and_time: soon + 2.days)
    sign_in
    post set_organization_path(id: theirs.id)
    get manage_path
    expect(response.body).to include("You have 2 contracts with Stars and Garters that can go in DK")
    expect(response.body.scan("can go in DK").size).to eq(1)
    expect(response.body).to include(my_place_contracts_path(organization_id: theirs.id))
  end
end
