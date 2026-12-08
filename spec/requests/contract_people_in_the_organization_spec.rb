# frozen_string_literal: true

require "rails_helper"

# The people a contractor adds to a contract read it, and see its dates, in
# the contractor's organization, as viewers of the production the dates are
# in (Tim, 2026-11-30: "Viewers in the contractor's organization";
# 2026-12-04: a viewer reads the contract). Nothing of it stays on My.
RSpec.describe "A person on a contract, in the contractor's organization", type: :request do
  let(:password) { "Password123!" }
  let!(:venue) { create(:organization, :pro, name: "Stars and Garters") }
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user).tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "Bootleg") }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "Bootleg") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let!(:location) { create(:location, organization: venue) }
  let(:night) { 1.month.from_now.in_time_zone(venue.time_zone).change(hour: 20, min: 0) }
  let!(:rental) { create(:space_rental, contract: contract, location: location, starts_at: night, ends_at: night + 2.hours) }
  let!(:show) { production.shows.create!(date_and_time: night, duration_minutes: 120, location: location, space_rental: rental) }
  let(:theirs) { Organization.find_by!(owner: user) }
  let!(:colleague) { create(:user, password: password) }
  let!(:colleague_person) { create(:person, user: colleague, name: "Robin Colleague").tap { |p| colleague.update!(default_person: p) } }

  def sign_in(who)
    post handle_signin_path, params: { email_address: who.email_address, password: password }
  end

  before do
    ContractLanding.arrive!(contract.reload) unless contract.connections.connected.exists?
    ContractPerson.create!(contract: contract, person: colleague_person, added_by: user)
  end

  it "makes them a viewer of the production the contract's dates are in, the moment they are added" do
    connection = contract.connections.connected.first
    expect(connection.linked_organization).to eq(theirs)
    expect(ProductionPermission.where(user: colleague, production: connection.linked_production).pluck(:role)).to eq([ "viewer" ])
    expect(theirs.organization_roles.find_by(user: colleague)&.company_role).to eq("member")
  end

  context "signed in" do
    before { sign_in(colleague) }

    it "opens the organization's Contracts in place of My Contracts, with only the contracts they are on" do
      get my_contracts_path
      expect(response).to redirect_to(manage_contracts_with_you_path)
      follow_redirect!

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Stars and Garters")
      # Reading, not running: no way into the section, and no settings.
      expect(response.body).not_to include("data-section-way-in=", "Dates, ticket sales, and payments")
      expect(response.body).to include(%(href="#{manage_contracts_with_you_path}"))
    end

    it "keeps the Contracts section itself for the organization's managers" do
      get my_contracts_path
      get manage_contracts_path
      expect(response).to redirect_to(manage_path)
      expect(flash[:notice]).to eq("That part of CocoScout is for your organization's managers.")
    end

    it "takes the contract's dates off My Shows & Events" do
      get my_shows_path
      expect(response.body).not_to include("data-contract-marker")
    end
  end

  it "shows nothing of someone else's contract to a viewer who isn't on it" do
    stranger = create(:user, password: password)
    create(:person, user: stranger).tap { |p| stranger.update!(default_person: p) }
    create(:organization_role, user: stranger, organization: theirs, company_role: "member")
    sign_in(stranger)
    post set_organization_path(id: theirs.id)

    get manage_contracts_with_you_path
    expect(response).to redirect_to(manage_path)
  end

  it "takes the contractor's own contract dates off My Shows & Events too" do
    sign_in(user)
    get my_shows_path
    expect(response.body).not_to include("data-contract-marker")
  end
end
