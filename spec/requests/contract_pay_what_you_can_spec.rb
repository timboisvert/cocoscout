# frozen_string_literal: true

require "rails_helper"

# A contract's nights are priced one way (Pay what you can, Tim
# 2026-12-19): its tiers and codes, or Pay what you can, one ticket with an
# optional minimum and how many to sell, stored beside the tiers in the
# contract's ticketing hash. The production takes the way when the
# contract takes effect, and an amendment can change it back.
RSpec.describe "Pay what you can on a contract" do
  let(:org) { create(:organization, :pro).tap { |o| TicketingProfile.for(o).update!(enabled: true, pwyc_enabled: true) } }
  let(:location) { create(:location, organization: org) }
  let(:nights) { [ 10.days.from_now.change(hour: 19, min: 30), 17.days.from_now.change(hour: 19, min: 30) ] }

  def booking(time) = { "location_id" => location.id, "starts_at" => time.iso8601, "ends_at" => (time + 3.hours).iso8601, "event_type" => "show" }

  def answer(pricing: "pay_what_you_can", minimum_on: "1", minimum: "10", quantity: "120")
    ContractTicketsAnswer.from_params(answer: "cocoscout", url: nil, open_sales: "1",
                                      ticketing_json: { tiers: [ { name: "General", price: 25, quantity: nil } ], discounts: [ { code: "pals", amount: 5, amount_type: "fixed" } ] }.to_json,
                                      way: { tickets_pricing: pricing, pwyc_minimum_on: minimum_on, pwyc_minimum: minimum, pwyc_quantity: quantity })
  end

  def contract_with(ticketing)
    create(:contract, organization: org, contractor_name: "Second City Players",
                      contract_start_date: nights.first.to_date, contract_end_date: nights.last.to_date,
                      draft_data: { "bookings" => nights.map { |t| booking(t) }, "payments" => [], "payment_structure" => "revenue_share",
                                    "payment_config" => { "who_sells_tickets" => "org", "settlement_basis" => "revenue_share",
                                                          "revenue_our_share" => 30, "revenue_settlement" => "per_event" },
                                    "ticketing" => ticketing })
  end

  it "stores the way beside the tiers, with no codes, and reads it back" do
    stored = answer.ticketing
    expect(stored.slice("pricing", "minimum", "quantity", "cocoscout", "discounts")).to eq(
      "pricing" => "pay_what_you_can", "minimum" => "10.00", "quantity" => 120, "cocoscout" => "on_sale", "discounts" => []
    )
    read = ContractTicketsAnswer.read(who: "org", answered: true, ticketing: stored, contractor_url: nil, organization: org)
    expect(read).to have_attributes(pricing: "pay_what_you_can", minimum_cents: 1_000, quantity: 120, way_words: "Pay what you can, minimum $10.00")
    expect(answer(minimum_on: "0").way_words).to eq("Pay what you can, any amount")
  end

  it "says what's wrong with the way" do
    expect(answer(minimum: "0.50").problem(org)).to eq("Enter a minimum amount of at least $1.00, or turn off the minimum.")
    expect(answer(quantity: "0").problem(org)).to eq("Enter how many tickets to sell, or leave it empty for as many as the room holds.")
    TicketingProfile.for(org).update!(pwyc_enabled: false)
    expect(answer.problem(org)).to eq("Your box office doesn't allow Pay what you can. Switch it on in Ticketing settings, Fees and taxes.")
    expect(answer(pricing: "fixed").problem(org)).to be_nil
  end

  it "sets the production up as Pay what you can when the contract takes effect, and back to a fixed price on an amendment" do
    contract = contract_with(answer.ticketing)
    contract.activate!
    setup = ProductionTicketing.find_by!(production: contract.production)
    live = setup.ticket_tiers.select(&:live?)
    expect(live.map { |t| [ t.name, t.pricing, t.price_cents, t.quantity ] }).to eq([ [ "Pay what you can", "pay_what_you_can", 1_000, 120 ] ])
    expect(org.ticket_discount_codes).to be_empty

    contract.update_draft_step(:ticketing, answer(pricing: "fixed").ticketing)
    TicketListingSync.for_contract(contract.reload)
    live = setup.reload.ticket_tiers.select(&:live?)
    expect(live.map { |t| [ t.name, t.pricing, t.price_cents ] }).to eq([ [ "General", "fixed", 2_500 ] ])
  end
end

RSpec.describe "Pay what you can on a contract's Tickets step", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:contract) { create(:contract, organization: org, contractor_name: "Second City Players", status: "draft") }

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    TicketingProfile.for(org).update!(enabled: true)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  it "asks how the nights are priced only once the box office allows it, and saves the way" do
    get manage_tickets_contract_wizard_path(contract)
    expect(response.body).not_to include("How are they priced?")

    TicketingProfile.for(org).update!(pwyc_enabled: true)
    get manage_tickets_contract_wizard_path(contract)
    box = Nokogiri::HTML(response.body).at_css("[data-contract-pwyc]")
    expect(box.text.squish).to include("Require a minimum amount", "Tickets to sell (optional)", "Buyers choose from your box office's amounts, $10, $20, and $30, or enter another amount.")

    post manage_tickets_contract_wizard_path(contract), params: { tickets_answer: "cocoscout", ticketing: { tiers: [], discounts: [] }.to_json, open_sales: "1",
                                                                  tickets_pricing: "pay_what_you_can", pwyc_minimum_on: "1", pwyc_minimum: "10", pwyc_quantity: "120" }
    expect(contract.reload.draft_ticketing.slice("pricing", "minimum", "quantity")).to eq("pricing" => "pay_what_you_can", "minimum" => "10.00", "quantity" => 120)
    get manage_tickets_contract_wizard_path(contract)
    expect(Nokogiri::HTML(response.body).at_css("#tickets_pricing_pay_what_you_can")["checked"]).to be_present
  end
end
