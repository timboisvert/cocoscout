# frozen_string_literal: true

require "rails_helper"

# One account (Tim, 2026-12-30): a bank account chosen with the Payment
# method button also funds payout runs. Only a bank chosen on that visit
# carries over; an organization whose two banks already differ is left alone.
RSpec.describe "Payment method and the payout funding source", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, email_address: "owner@sg.example", password: password) }
  let!(:owner_person) { create(:person, user: owner, name: "Tim Owner") }
  let(:org) do
    create(:organization, :pro, name: "Stars & Garters", owner: owner, stripe_customer_id: "cus_sg",
                                funding_payment_method_id: "pm_chase", funding_payment_method_type: "us_bank_account",
                                funding_payment_method_label: "Chase •••• 2833")
  end

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    allow(Stripe::BillingPortal::Session).to receive(:create).and_return(double(url: "https://billing.stripe.com/p"))
  end

  def billing_default(id)
    allow(Stripe::Customer).to receive(:retrieve).with("cus_sg")
      .and_return(Stripe::Customer.construct_from(id: "cus_sg", invoice_settings: { default_payment_method: id }))
  end

  it "sends the portal back through the return page" do
    billing_default("pm_old")
    expect(Stripe::BillingPortal::Session).to receive(:create)
      .with(hash_including(customer: "cus_sg", return_url: manage_billing_portal_return_url))
      .and_return(double(url: "https://billing.stripe.com/p"))
    post manage_billing_portal_path
    expect(response).to redirect_to("https://billing.stripe.com/p")
  end

  it "funds payout runs from a bank account chosen on this visit" do
    billing_default("pm_old")
    post manage_billing_portal_path

    billing_default("pm_new")
    allow(Stripe::PaymentMethod).to receive(:retrieve).with("pm_new")
      .and_return(double(type: "us_bank_account", us_bank_account: double(bank_name: "First Bank", last4: "4411")))
    get manage_billing_portal_return_path

    expect(response).to redirect_to(section_manage_organization_path(org, section: "billing"))
    expect(org.reload.funding_payment_method_id).to eq("pm_new")
    expect(org.funding_payment_method_label).to eq("First Bank •••• 4411")
  end

  it "leaves the funding bank alone when the visit changed nothing, even if the two already differ" do
    billing_default("pm_old")
    post manage_billing_portal_path
    expect(Stripe::PaymentMethod).not_to receive(:retrieve)
    get manage_billing_portal_return_path

    expect(org.reload.funding_payment_method_id).to eq("pm_chase")
  end

  it "leaves the funding bank alone when a card was chosen for bills" do
    billing_default("pm_old")
    post manage_billing_portal_path

    billing_default("pm_card")
    allow(Stripe::PaymentMethod).to receive(:retrieve).with("pm_card").and_return(double(type: "card"))
    get manage_billing_portal_return_path

    expect(org.reload.funding_payment_method_id).to eq("pm_chase")
  end

  it "changes nothing on a return that didn't start at the Payment method button" do
    billing_default("pm_new")
    expect(Stripe::PaymentMethod).not_to receive(:retrieve)
    get manage_billing_portal_return_path

    expect(response).to redirect_to(section_manage_organization_path(org, section: "billing"))
    expect(org.reload.funding_payment_method_id).to eq("pm_chase")
  end
end
