# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Manage::ContractWizard payments (v2 direction)", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:contract) { create(:contract, organization: org, status: :draft) }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  # Who sells is the Tickets step's answer, given before Financials: "org"
  # here is "we sell them somewhere else", nil is "no tickets".
  def save_payments(structure:, config:, who_sells: nil, payments: [ { "amount" => 100, "direction" => "incoming" } ])
    answer_tickets(contract, { "org" => "elsewhere", "contractor" => "contractor" }.fetch(who_sells, "none"))
    post manage_payments_contract_wizard_path(contract), params: {
      payments: payments.to_json,
      payment_structure: structure,
      payment_config: config.to_json
    }
    contract.reload
  end

  it "Case 1 — revenue share, we sell → payments stamped outgoing" do
    save_payments(structure: "revenue_share", config: { "revenue_our_share" => 30 }, who_sells: "org")
    expect(contract.draft_payment_config["who_sells_tickets"]).to eq("org")
    expect(contract.draft_payment_config["settlement_basis"]).to eq("revenue_share")
    expect(contract.draft_payments.map { |p| p["direction"] }).to all(eq("outgoing"))
  end

  it "keeps who sells, and their link, as the Tickets step left them, whatever the form sends" do
    answer_tickets(contract, "contractor", url: "https://www.eventbrite.com/e/123")
    post manage_payments_contract_wizard_path(contract), params: { payments: [].to_json, payment_structure: "flat_fee", payment_config: {}.to_json,
                                                                  who_sells_tickets: "org", contractor_tickets_url: "https://example.com/other" }
    config = contract.reload.draft_payment_config
    expect(config.values_at("who_sells_tickets", "contractor_tickets_url")).to eq([ "contractor", "https://www.eventbrite.com/e/123" ])
  end

  it "turns away a deal that doesn't fit the Tickets answer" do
    # A split with no tickets.
    answer_tickets(contract, "none")
    post manage_payments_contract_wizard_path(contract), params: { payments: [].to_json, payment_structure: "revenue_share", payment_config: {}.to_json }
    expect(response).to redirect_to(manage_payments_contract_wizard_path(contract))
    expect(flash[:alert]).to include("A revenue share needs tickets")
    expect(contract.reload.draft_data).not_to have_key("payment_structure")

    # Tickets minus our fee when the contractor sells them.
    answer_tickets(contract, "contractor")
    post manage_payments_contract_wizard_path(contract),
         params: { payments: [].to_json, payment_structure: "flat_fee", payment_config: { "flat_fee_direction" => "ticket_revenue_minus_fee" }.to_json }
    expect(flash[:alert]).to include("only works when we sell the tickets")
  end

  it "offers Tickets Minus Fee as its own card only when we sell the tickets" do
    answer_tickets(contract, "elsewhere")
    get manage_payments_contract_wizard_path(contract)
    expect(response.body).to include(%(data-structure="minus_fee"), "Tickets Minus Fee")
    # ...and the flat fee's own question is the two plain directions.
    expect(response.body).not_to include(%(name="flat_fee_direction_choice" value="ticket_revenue_minus_fee"))

    answer_tickets(contract, "contractor")
    get manage_payments_contract_wizard_path(contract)
    expect(response.body).not_to include(%(data-structure="minus_fee"))
    expect(response.body).to include("reports the sales for each date, and pays us our share")
  end

  it "Case 2 — revenue share, they sell → payments stamped incoming" do
    save_payments(structure: "revenue_share", config: { "revenue_our_share" => 30 }, who_sells: "contractor")
    expect(contract.draft_payments.map { |p| p["direction"] }).to all(eq("incoming"))
  end

  it "Case 3 — flat fee minus ticket revenue → outgoing" do
    save_payments(who_sells: "org", structure: "flat_fee",
                  config: { "flat_fee_direction" => "ticket_revenue_minus_fee", "flat_fee_amount" => 500 },
                  payments: [ { "amount" => 0, "amount_tbd" => true, "direction" => "incoming" } ])
    expect(contract.draft_payment_config["settlement_basis"]).to eq("revenue_minus_fee")
    expect(contract.draft_payments.map { |p| p["direction"] }).to all(eq("outgoing"))
  end

  it "Case 4 — flat rental incoming → incoming" do
    save_payments(structure: "flat_fee",
                  config: { "flat_fee_direction" => "incoming", "flat_fee_amount" => 1000 },
                  payments: [ { "amount" => 1000, "direction" => "outgoing" } ])
    expect(contract.draft_payment_config["settlement_basis"]).to eq("flat")
    expect(contract.draft_payments.map { |p| p["direction"] }).to all(eq("incoming"))
  end
end
