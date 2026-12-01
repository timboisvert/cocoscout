# frozen_string_literal: true

require "rails_helper"

# The first visit to an organization made for a contractor (ContractLanding;
# Tim, 2026-11-30): no notice is sent, so their next sign-in opens it, once.
RSpec.describe "The first visit to an organization made for a contractor", type: :request do
  let(:password) { "Password123!" }
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, name: "inbox.athena").tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "It Left The Group Chat") }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "It Left The Group Chat") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end

  def sign_in
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  it "opens the organization's welcome page at the next sign-in, greeting the organization and never the person" do
    sign_in
    expect(response).to redirect_to(manage_welcome_path)
    follow_redirect!

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Welcome to It Left The Group Chat").and include("Stars and Garters has a contract with you")
    expect(response.body).to include("It costs nothing")
    expect(response.body).not_to include("Welcome, ")
    expect(response.body).not_to include("Welcome inbox.athena")
    expect(Organization.find_by!(owner: user).first_opened_at).to be_present
  end

  it "shows it once: the sign-in after that lands where they last were" do
    sign_in
    follow_redirect!
    get signout_path
    sign_in

    expect(response).not_to redirect_to(manage_welcome_path)
    get manage_welcome_path
    expect(response).to have_http_status(:ok)
  end

  it "takes someone who was already signed in there from their My home" do
    Organization.where(owner: user).update_all(first_opened_at: Time.current)
    sign_in
    Organization.where(owner: user).update_all(first_opened_at: nil)

    get my_dashboard_path
    expect(response).to redirect_to(manage_welcome_path)
  end

  it "asks someone who runs an organization where an unplaced contract should go, once, at their next sign-in" do
    # A contractor who ran an organization before contracts landed by
    # themselves: their contract lives nowhere, and nobody has asked.
    runs = create(:user, password: password)
    runs_person = create(:person, user: runs, name: "Carded Person").tap { |p| runs.update!(default_person: p) }
    create(:organization_role, :manager, user: runs, organization: create(:organization, owner: runs, name: "Carded"))
    carded = create(:contractor, organization: venue, person: runs_person, name: "Yas, and! Comedy")
    carded_show = create(:production, organization: venue, production_type: "third_party", name: "Carded")
    unplaced = create(:contract, :active, organization: venue, production: carded_show, contractor: carded, contractor_name: carded.name)
    unplaced.update_columns(connect_offered_at: nil)
    Notification.where(user: runs).delete_all

    post handle_signin_path, params: { email_address: runs.email_address, password: password }
    expect(response).to redirect_to(my_connect_contract_path(unplaced))
    expect(unplaced.reload.connect_offered_at).to be_present

    get signout_path
    post handle_signin_path, params: { email_address: runs.email_address, password: password }
    expect(response).not_to redirect_to(my_connect_contract_path(unplaced))
  end

  it "has no welcome page for an organization someone started themselves" do
    other = create(:user, password: password)
    create(:person, user: other).tap { |p| other.update!(default_person: p) }
    mine = create(:organization, owner: other)
    create(:organization_role, :manager, user: other, organization: mine)
    post handle_signin_path, params: { email_address: other.email_address, password: password }

    get manage_welcome_path
    expect(response).to redirect_to(manage_path)
  end
end
