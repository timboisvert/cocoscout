# frozen_string_literal: true

require "rails_helper"

# Changing the deal: Tickets is its own step before Financials (the same one
# question as a new contract's), and Services its own step after the dates.
# They used to share one step, which is why this file and the Services
# step's address still say ticketing_tech.
RSpec.describe "Manage::Contracts amend tickets & services", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }

  let(:contract) do
    create(:contract, :active, organization: org, draft_data: {
      "payment_config" => { "who_sells_tickets" => "org" },
      "ticketing" => { "tiers" => [ { "name" => "General", "price" => 25.0 } ], "cocoscout" => "on_sale" },
      "services" => []
    })
  end
  let!(:service_option) do
    org.house_services.create!(name: "Technical services", default_price_cents: 2500, unit: "hourly", offered_on_contracts: true)
  end

  before do
    enable_ticketing(org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  it "renders the Tickets step prefilled with the contract's answer and tiers, and Services with the services alone" do
    get amend_tickets_manage_contract_path(contract)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Where do people get tickets for these nights?", "General")
    expect(response.body).to match(/name="tickets_answer"[^>]*value="cocoscout"[^>]*checked/)

    get amend_ticketing_tech_manage_contract_path(contract)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Technical services")
    expect(response.body).not_to include("Ticket tiers")
  end

  it "stages ticket and service edits in amend_data without touching the live contract" do
    post save_amend_tickets_manage_contract_path(contract), params: {
      tickets_answer: "cocoscout", open_sales: "1", shares_ticket_sales: "0",
      ticketing: { tiers: [ { name: "VIP", price: 50 } ], discounts: [] }.to_json
    }
    expect(response).to redirect_to(amend_payments_manage_contract_path(contract))

    post save_amend_ticketing_tech_manage_contract_path(contract), params: {
      services: { "0" => { include: "1", name: "Technical services", unit: "hourly", quantity: "3", unit_price: "25", direction: "incoming" } }
    }
    expect(response).to redirect_to(amend_review_manage_contract_path(contract))

    # Live contract is unchanged until amendments are applied.
    expect(contract.reload.draft_services).to eq([])
    expect(contract.draft_ticketing["tiers"].first["name"]).to eq("General")
    expect(contract.shares_ticket_sales).to be(true)

    # Edits are staged in amend_data: the seller didn't change, so the deal
    # config isn't staged at all.
    expect(contract.amend_data["services"].first["name"]).to eq("Technical services")
    expect(contract.amend_data["ticketing"]["tiers"].first["name"]).to eq("VIP")
    # Ticket sales always go to the people on a contract (Tim, 2026-12-06):
    # nothing sent to this step switches that off.
    expect(contract.amend_data).not_to have_key("shares_ticket_sales")
    expect(contract.amend_data).not_to have_key("payment_config")

    post apply_amendments_manage_contract_path(contract)
    expect(contract.reload.shares_ticket_sales).to be(true)
  end

  it "stages nothing when the Tickets step is passed through unchanged" do
    post save_amend_tickets_manage_contract_path(contract), params: {
      tickets_answer: "cocoscout", open_sales: "1", shares_ticket_sales: "1",
      ticketing: { tiers: [ { name: "General", price: 25.0 } ], discounts: [] }.to_json
    }
    expect(contract.reload.amend_data).to eq({})
  end

  # Tim, 2026-12-21: a contract changed to Pay what you can, its tiers left
  # as they were, reached Review as "No Changes to Apply".
  it "stages a change to Pay what you can, and Review reads it as a change" do
    TicketingProfile.for(org).update!(pwyc_enabled: true)
    post save_amend_tickets_manage_contract_path(contract), params: {
      tickets_answer: "cocoscout", open_sales: "1", tickets_pricing: "pay_what_you_can", pwyc_minimum_on: "1", pwyc_minimum: "5", pwyc_quantity: "16",
      ticketing: { tiers: [ { name: "General", price: 25.0 } ], discounts: [] }.to_json
    }
    expect(response).to redirect_to(amend_payments_manage_contract_path(contract))
    expect(contract.reload.amend_data["ticketing"]).to include("pricing" => "pay_what_you_can", "minimum" => "5.00", "quantity" => 16)

    get amend_review_manage_contract_path(contract)
    expect(response.body).to include("Tickets, as they'll be", "Pay what you can")
    expect(response.body).not_to include("No Changes to Apply")

    # A different minimum alone is a change as well.
    post apply_amendments_manage_contract_path(contract)
    expect(contract.reload.draft_ticketing["pricing"]).to eq("pay_what_you_can")
    post save_amend_tickets_manage_contract_path(contract), params: {
      tickets_answer: "cocoscout", open_sales: "1", tickets_pricing: "pay_what_you_can", pwyc_minimum_on: "1", pwyc_minimum: "8", pwyc_quantity: "16",
      ticketing: { tiers: [ { name: "General", price: 25.0 } ], discounts: [] }.to_json
    }
    expect(contract.reload.amend_data["ticketing"]).to include("minimum" => "8.00")
  end

  it "sends a deal back to Financials when the seller changed and the deal wasn't saved again" do
    contract.update!(draft_data: contract.draft_data.merge("payment_structure" => "revenue_share"))
    post save_amend_tickets_manage_contract_path(contract), params: { tickets_answer: "contractor", contractor_url: "eventbrite.com/e/9" }
    staged = contract.reload.amend_data["payment_config"]
    expect(staged.values_at("who_sells_tickets", "contractor_tickets_url", "deal_needs_review")).to eq([ "contractor", "https://eventbrite.com/e/9", true ])

    post apply_amendments_manage_contract_path(contract)
    expect(response).to redirect_to(amend_payments_manage_contract_path(contract))
    expect(flash[:alert]).to include("Save Financials again")
    expect(contract.reload.who_sells_tickets).to eq("org")

    # Saving Financials settles it.
    post save_amend_payments_manage_contract_path(contract), params: {
      payment_structure: "revenue_share", payment_config: { "revenue_our_share" => 30 }.to_json,
      payments: [ { "description" => "Revenue Share Settlement", "amount" => 0, "amount_tbd" => true } ].to_json
    }
    amend = contract.reload.amend_data
    expect(amend["payment_config"]).not_to have_key("deal_needs_review")
    expect(amend["payments"].first["direction"]).to eq("incoming") # they sell, so they pay us our share
  end

  it "requires a tier on CocoScout when the organization requires tickets to be entered, and not when it doesn't" do
    post save_amend_tickets_manage_contract_path(contract), params: { tickets_answer: "cocoscout", ticketing: { tiers: [], discounts: [] }.to_json }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Add at least one ticket tier to sell these nights on CocoScout.")
    expect(contract.reload.amend_data).to eq({})

    org.update!(contracts_require_tickets: false)
    post save_amend_tickets_manage_contract_path(contract), params: { tickets_answer: "cocoscout", open_sales: "1", ticketing: { tiers: [], discounts: [] }.to_json }
    expect(response).to redirect_to(amend_payments_manage_contract_path(contract))
    # Nothing to sell yet, so sales can't open.
    expect(contract.reload.amend_data["ticketing"].values_at("tiers", "cocoscout")).to eq([ [], "setup_only" ])
  end

  it "applies staged ticketing & service changes, billing the new services" do
    contract.update_amend_data(
      "ticketing" => { "tiers" => [ { "name" => "VIP", "price" => 50.0 } ], "discounts" => [] },
      "services" => [ { "name" => "Technical services", "quantity" => 3, "unit_price" => 25, "unit" => "hourly", "direction" => "incoming" } ]
    )

    expect {
      post apply_amendments_manage_contract_path(contract)
    }.to change { contract.contract_payments.where(description: "Technical services").count }.by(1)

    contract.reload
    expect(contract.draft_services.first["name"]).to eq("Technical services")
    expect(contract.contract_payments.find_by(description: "Technical services").amount).to eq(75)
    expect(contract.draft_ticketing["tiers"].first["name"]).to eq("VIP")
    # amend staging is cleared after applying.
    expect(contract.amend_data).to eq({})
  end

  it "re-billing services drops the old pending payment and bills the new one" do
    contract.update_draft_step(:services, [ { "name" => "Technical services", "quantity" => 2, "unit_price" => 25, "unit" => "hourly", "direction" => "incoming" } ])
    old = contract.contract_payments.create!(description: "Technical services", amount: 50, direction: "incoming", due_date: Date.current, status: "pending")

    contract.update_amend_data(
      "services" => [ { "name" => "Technical services", "quantity" => 4, "unit_price" => 25, "unit" => "hourly", "direction" => "incoming" } ]
    )
    post apply_amendments_manage_contract_path(contract)

    expect(ContractPayment.exists?(old.id)).to be(false)
    expect(contract.reload.contract_payments.find_by(description: "Technical services").amount).to eq(100)
  end

  it "leaves an already-paid service payment untouched when re-billing" do
    contract.update_draft_step(:services, [ { "name" => "Technical services", "quantity" => 2, "unit_price" => 25, "unit" => "hourly", "direction" => "incoming" } ])
    paid = contract.contract_payments.create!(description: "Technical services", amount: 50, direction: "incoming", due_date: Date.current, status: "paid")

    contract.update_amend_data("services" => [])
    post apply_amendments_manage_contract_path(contract)

    expect(ContractPayment.exists?(paid.id)).to be(true)
  end

  # The per-event services date list must reflect the contract's schedule as
  # amended: real rentals (not the creation wizard's stale draft bookings),
  # plus dates being added in this amendment, minus dates being removed.
  describe "per-event services date list" do
    let!(:per_event_option) do
      org.house_services.create!(name: "Booth Tech", default_price_cents: 2500, unit: "hourly",
                                 offered_on_contracts: true, contract_booking_mode: "per_event")
    end
    let!(:rental) do
      create(:space_rental, contract: contract,
        starts_at: Time.zone.parse("2026-08-20 18:00"), ends_at: Time.zone.parse("2026-08-20 21:00"))
    end

    it "lists the contract's real rentals, not the creation wizard's draft bookings" do
      # Simulate a contract whose draft bookings predate an applied amendment.
      contract.update_draft_step(:bookings, [ { "starts_at" => Time.zone.parse("2026-07-01 18:00").iso8601, "duration" => "2" } ])

      get amend_ticketing_tech_manage_contract_path(contract)

      expect(response.body).to include("Thu, Aug 20")
      expect(response.body).not_to include("Wed, Jul 1")
    end

    it "includes dates staged for addition in this amendment" do
      contract.update_amend_data(
        "new_bookings" => [ { "starts_at" => Time.zone.parse("2026-10-15 19:00").iso8601, "duration" => "3" } ]
      )

      get amend_ticketing_tech_manage_contract_path(contract)

      expect(response.body).to include("Thu, Aug 20")
      expect(response.body).to include("Thu, Oct 15")
    end

    it "excludes dates staged for removal in this amendment" do
      contract.update_amend_data("removed_rental_ids" => [ rental.id ])

      get amend_ticketing_tech_manage_contract_path(contract)

      expect(response.body).not_to include("Thu, Aug 20")
    end
  end

  # Renaming is Basic info's job (Tim, 2026-10-18); the deal's bookings step
  # carries no production name.
  describe "production name" do
    let!(:production) { create(:production, organization: org, name: "Music & Improv Show").tap { |p| contract.update!(production: p) } }

    it "is not on the bookings step, and a stray one posted there changes nothing" do
      contract.update!(production_name: "Music & Improv Show")
      get amend_bookings_manage_contract_path(contract)
      expect(response.body).not_to include('name="production_name"')

      post save_amend_bookings_manage_contract_path(contract), params: {
        production_name: "The Midnight Riot",
        booking_rules_json: "[]",
        removed_rental_ids: "[]"
      }
      post apply_amendments_manage_contract_path(contract)

      expect(contract.reload.production_name).to eq("Music & Improv Show")
      expect(production.reload.name).to eq("Music & Improv Show")
    end
  end
end
