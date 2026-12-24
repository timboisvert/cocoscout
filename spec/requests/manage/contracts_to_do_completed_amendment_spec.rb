# frozen_string_literal: true

require "rails_helper"

# Tim, 2026-12-24: an amendment sent for signature on Ringless Sisters Circus
# was missing from To do on the Contracts page. The contract's dates were all
# done, so it was "completed", and To do read only active contracts and drafts.
RSpec.describe "To do on the Contracts page, for a completed contract being amended", type: :request do
  let(:password) { "Password123!" }
  let!(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Lakeview Repertory") }
  let!(:production) { create(:production, organization: org, production_type: "third_party", name: "Ringless Sisters Circus") }
  let!(:contract) do
    create(:contract, :active, organization: org, production: production, contractor_name: "Jo Park", contractor_email: "jo@example.com")
  end

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
    contract.update_columns(status: "completed", signing_mode: "esign")
  end

  def page = Nokogiri::HTML(response.body).text.squish

  it "lists the contract while its amendment is out for signature" do
    get manage_contracts_path
    expect(response).to have_http_status(:ok)
    expect(page).not_to include("To do (")

    contract.cut_version!(requires_signature: true).update_columns(staged_amendment: { "note" => "A date added" })
    contract.update_columns(signing_state: "out_for_signature")
    expect(contract.reload.amendment_pending?).to be(true)

    get manage_contracts_path
    expect(page).to include("To do (1)", "Amendment out for signature")
  end
end
