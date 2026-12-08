# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Manage::ContractWizard reordered flow", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:location) { create(:location, organization: org) }
  let!(:contract) do
    create(:contract, organization: org, status: :draft, wizard_step: 7,
                      contract_start_date: Date.current, contract_end_date: Date.current + 7.days,
                      draft_data: {
                        "bookings" => [
                          { "location_id" => location.id, "starts_at" => 1.day.from_now.iso8601,
                            "ends_at" => (1.day.from_now + 2.hours).iso8601 }
                        ]
                      })
  end

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "renders each step of the new flow" do
    answer_tickets(contract)
    { bookings: :manage_bookings_contract_wizard_path,
      tickets: :manage_tickets_contract_wizard_path,
      deal: :manage_payments_contract_wizard_path,
      dates: :manage_review_dates_contract_wizard_path,
      services: :manage_tech_contract_wizard_path,
      documents: :manage_documents_contract_wizard_path,
      review: :manage_review_contract_wizard_path }.each do |_name, helper|
      get public_send(helper, contract)
      expect(response).to have_http_status(:ok), "expected #{helper} to render"
    end
  end

  it "the financials step is titled 'Financials' and carries the Tickets answer as one line, with Review the dates next" do
    answer_tickets(contract, "contractor")
    get manage_payments_contract_wizard_path(contract)
    expect(response.body).to include("Financials")
    # Who sells is the Tickets step's question: here it's a line with a way back.
    expect(response.body).not_to include("Who sells the tickets?")
    expect(response.body).to include("Tickets:</span> #{ERB::Util.html_escape(contract.contractor_name)} sells them.")
    expect(response.body).to include(%(href="#{manage_tickets_contract_wizard_path(contract)}"))
    expect(response.body).to include("Next: Review the dates")
  end

  it "the services step replaces Tech and is skippable" do
    get manage_tech_contract_wizard_path(contract)
    expect(response.body).to include("Services")
    expect(response.body).to include("Skip — no services")
    expect(response.body).not_to include(">Tech<")
  end

  it "a fresh service line defaults its settlement to the payout deduction when the deal pays them" do
    org.house_services.create!(name: "Booth Tech", default_price_cents: 2500, unit: "hourly", offered_on_contracts: true)
    contract.update!(draft_data: contract.draft_data.merge("payment_config" => { "flat_fee_direction" => "outgoing" }))

    get manage_tech_contract_wizard_path(contract)
    settlement_select = response.body[/<select[^>]*\[settlement\].*?<\/select>/m]
    expect(settlement_select).to include(%(selected="selected" value="payout_deduction"))
  end

  it "offers no settlement choice on a deal where they pay us — the service is a direct charge folded into the event's payment" do
    org.house_services.create!(name: "Booth Tech", default_price_cents: 2500, unit: "hourly", offered_on_contracts: true)

    get manage_tech_contract_wizard_path(contract)
    expect(response.body).not_to include("Taken out of their payout")
    expect(response.body).to include(%(name="services[0][settlement]" value="direct"))
  end

  it "reorders the redirect chain: schedule → tickets → financials → review the dates → services → documents → review" do
    # the old schedule preview just lands on the deal
    get manage_schedule_preview_contract_wizard_path(contract)
    expect(response).to redirect_to(manage_payments_contract_wizard_path(contract))

    # tickets → the deal
    post manage_tickets_contract_wizard_path(contract), params: { tickets_answer: "none" }
    expect(response).to redirect_to(manage_payments_contract_wizard_path(contract))

    # the deal → its dates
    post manage_payments_contract_wizard_path(contract),
         params: { payments: [].to_json, payment_structure: "flat_fee", payment_config: {}.to_json }
    expect(response).to redirect_to(manage_review_dates_contract_wizard_path(contract))

    # the dates → services
    post manage_review_dates_contract_wizard_path(contract)
    expect(response).to redirect_to(manage_tech_contract_wizard_path(contract))

    # services → documents
    post manage_tech_contract_wizard_path(contract), params: { tech_provider: "them" }
    expect(response).to redirect_to(manage_documents_contract_wizard_path(contract))
  end

  describe "the Tickets step" do
    it "comes before Financials: a draft with no answer is sent to it from Financials" do
      get manage_payments_contract_wizard_path(contract)
      expect(response).to redirect_to(manage_tickets_contract_wizard_path(contract))

      post manage_payments_contract_wizard_path(contract),
           params: { payments: [].to_json, payment_structure: "flat_fee", payment_config: {}.to_json }
      expect(response).to redirect_to(manage_tickets_contract_wizard_path(contract))
    end

    it "is in the step strip of every contract, whoever sells the tickets" do
      # The step bar's label, not the sidebar's Ticketing item.
      step_label = /whitespace-nowrap [^"]*"\s*>Tickets</
      %w[contractor none elsewhere].each do |answer|
        answer_tickets(contract, answer)
        get manage_payments_contract_wizard_path(contract)
        expect(response.body).to match(step_label), "expected the Tickets step with #{answer}"
        expect(response.body).not_to match(/whitespace-nowrap [^"]*"\s*>Ticketing</)
      end
    end

    it "lands an old Ticketing step address on Tickets" do
      get manage_ticketing_contract_wizard_path(contract)
      expect(response).to redirect_to(manage_tickets_contract_wizard_path(contract))
    end

    it "is not folded into the Financials step" do
      answer_tickets(contract, "elsewhere")

      get manage_payments_contract_wizard_path(contract)

      expect(response.body).not_to include("Ticket tiers")
      expect(response.body).not_to include(%(type="radio" name="who_sells_tickets"))
    end
  end
end
