# frozen_string_literal: true

require "rails_helper"

# The superadmin's side of nonprofits (1.6): which organizations said they
# are one, and the mark "On the IRS list", set by hand after looking the
# EIN up.
RSpec.describe "Superadmin and nonprofits", type: :request do
  let(:password) { "Password123!" }
  let(:superadmin) { create(:user, email_address: "boisvert@gmail.com", password: password) }
  let(:owner) { create(:user, password: password) }
  let(:organization) { create(:organization, owner: owner, name: "Riverside Players") }

  before { post handle_signin_path, params: { email_address: superadmin.email_address, password: password } }

  def nonprofit!
    organization.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" }, payer: { legal_name: "Riverside Players, Inc.", ein: "364471902" })
  end

  it "marks a nonprofit as on the IRS list, and takes the mark off" do
    nonprofit!
    get organization_detail_path(organization)
    expect(response.body).to include("Riverside Players said it is a 501(c)(3).").and include("36-4471902").and include("Mark as on the IRS list")

    patch organization_irs_list_path(organization), params: { on_list: "1" }
    expect(response).to redirect_to(organization_detail_path(organization))
    expect(Organization.find(organization.id).nonprofit_status).to be_irs_confirmed
    expect(organization.nonprofit_profile.reload.irs_confirmed_by).to eq(superadmin)

    get organization_detail_path(organization)
    expect(response.body).to include("Take the mark off")

    patch organization_irs_list_path(organization), params: { on_list: "0" }
    expect(Organization.find(organization.id).nonprofit_status).not_to be_irs_confirmed
  end

  it "marks nothing for an organization that is not a nonprofit" do
    patch organization_irs_list_path(organization), params: { on_list: "1" }
    expect(response).to redirect_to(organization_detail_path(organization))
    expect(flash[:alert]).to include("has not said it is a nonprofit")

    get organization_detail_path(organization)
    expect(response.body).to include("Riverside Players has not said it is a nonprofit.")
    expect(response.body).not_to include("Mark as on the IRS list")
  end

  it "lists the nonprofits by themselves" do
    nonprofit!
    other = create(:organization, name: "Corner Comedy Club")
    get organizations_list_path
    expect(response.body).to include("Nonprofits (1)").and include("Corner Comedy Club")

    get organizations_list_path(nonprofit: "1")
    expect(response.body).to include("Riverside Players")
    expect(response.body).not_to include(other.name)
  end

  it "is the superadmin's alone" do
    nonprofit!
    get signout_path
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    patch organization_irs_list_path(organization), params: { on_list: "1" }
    expect(Organization.find(organization.id).nonprofit_status).not_to be_irs_confirmed
  end
end
