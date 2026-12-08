# frozen_string_literal: true

require "rails_helper"

# The pages a contract's card opens (a date request, reporting ticket sales)
# are the same from My Contracts and from the organization the contract
# lives in (ContractsHome; Tim, 2026-11-30: contract things leave My). Each
# goes back to the list its visitor came from.
RSpec.describe "Where a contract's pages go back to", type: :request do
  let(:password) { "Password123!" }
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user).tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "It Left The Group Chat") }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "It Left The Group Chat") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let!(:location) { create(:location, organization: venue) }
  let(:night) { 1.month.from_now.in_time_zone(venue.time_zone).change(hour: 20, min: 0) }
  let!(:rental) { create(:space_rental, contract: contract, location: location, starts_at: night, ends_at: night + 2.hours) }
  let!(:show) { production.shows.create!(date_and_time: night, duration_minutes: 120, location: location, space_rental: rental) }

  before do
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_welcome_path
  end

  def request_a_question
    post my_ask_contract_date_path(contract), params: { show_id: show.id, kind: "question", note: "Is load-in at 6?" }
  end

  it "goes back to the contract's page in the organization's Contracts after a request made from there" do
    get manage_contracts_with_you_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include(manage_contract_with_you_path(contract))

    get manage_contract_with_you_path(contract)
    expect(response).to have_http_status(:ok)

    expect { request_a_question }.to change(contract.date_requests, :count).by(1)
    expect(response).to redirect_to(manage_contract_with_you_path(contract))
  end

  it "opens a contract's own page in the organization from its My address" do
    get my_contract_path(contract)
    expect(response).to redirect_to(manage_contract_with_you_path(contract))
  end

  it "opens the organization's Contracts in place of My Contracts, since their only contract lives there" do
    get my_contracts_path
    expect(response).to redirect_to(manage_contracts_with_you_path)
    expect(ContractLanding.home_for(user)).to eq(Organization.find_by!(owner: user))
  end

  # Until 2026-12-04 a contract that lived nowhere kept My Contracts. Its
  # card is in their organization now (ContractLanding.homes_for).
  it "has no My Contracts while another contract of theirs lives nowhere: that one is in the organization too" do
    create(:contract, :completed, organization: venue, production: production, contractor: contractor,
                                  contractor_name: contractor.name, contractor_email: contractor.email)
    expect(ContractLanding.home_for(user)).to eq(Organization.find_by!(owner: user))
    get my_contracts_path
    expect(response).to redirect_to(manage_contracts_with_you_path)
    follow_redirect!
    expect(response.body.scan("data-contract-row=").size).to eq(2)

    request_a_question
    expect(response).to redirect_to(manage_contract_with_you_path(contract))
  end

  it "draws a card's own page under the organization, and keeps them in production mode" do
    contract.update!(contractor_reports_sales: true) if contract.respond_to?(:contractor_reports_sales=)
    get manage_contracts_with_you_path
    get my_report_contract_sales_path(contract)

    if response.redirect?
      expect(response).to redirect_to(manage_contracts_with_you_path)
    else
      expect(response.body).to include(manage_contracts_with_you_path)
      expect(response.body).not_to include(%(href="#{my_contracts_path}"))
    end
    expect(user.reload.last_mode).to eq("manage")
  end

  it "still goes back to the organization when the contract is no longer connected to it: its card stays there" do
    get manage_contracts_with_you_path
    contract.connections.update_all(status: "unlinked")

    request_a_question
    expect(response).to redirect_to(manage_contract_with_you_path(contract))
  end
end
