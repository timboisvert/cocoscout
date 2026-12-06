# frozen_string_literal: true

require "rails_helper"

# The Tickets step (Tim, 2026-11-29): one question, "Where do people get
# tickets for these nights?", before Financials. On CocoScout carries the
# tiers, the codes, when sales open, and whether the contract's people see
# them; sold somewhere else, or by the contractor, carries one link; no
# tickets carries nothing. "On CocoScout" is only offered while ticketing is
# enabled for the organization (Tim, 2026-11-30).
RSpec.describe "Contract wizard Tickets step", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:contract) { create(:contract, organization: org, contractor_name: "Rental Co", status: "draft") }
  let(:tiers) { [ { name: "General", price: 20, quantity: 60 }, { name: "VIP", price: 50 } ] }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def save(**params)
    post manage_tickets_contract_wizard_path(contract), params: params
    contract.reload
  end

  def answers
    Nokogiri::HTML(response.body).css('input[name="tickets_answer"]').map { |radio| radio["value"] }
  end

  context "with ticketing enabled" do
    before { enable_ticketing(org) }

    it "offers the four answers, starting on CocoScout, with tiers and codes added through modals" do
      get manage_tickets_contract_wizard_path(contract)

      expect(response).to have_http_status(:ok)
      expect(answers).to eq(%w[cocoscout elsewhere contractor none])
      expect(response.body).to match(/name="tickets_answer"[^>]*value="cocoscout"[^>]*checked/)
      expect(response.body).to include("Where do people get tickets for these nights?", "Rental Co sells them",
                                       "Add a ticket tier", "Add a discount code",
                                       %(data-contract-ticketing-target="tierModal"), %(data-contract-ticketing-target="discountModal"),
                                       %(data-contract-ticketing-target="tierSeats"),
                                       "Open sales when the contract takes effect")
      # The step bar: Tickets sits before Financials.
      expect(response.body.index(">Tickets</span>")).to be < response.body.index(">Financials</span>")
    end

    it "saves On CocoScout with its tiers and codes, opens sales, and goes on to Financials" do
      discounts = [ { code: "FRIENDS", amount: 10, amount_type: "percent", applies_to: "all", tier_names: [] },
                    { code: "VIPONLY", amount: 5, amount_type: "fixed", applies_to: "specific", tier_names: [ "VIP" ] } ]
      save(tickets_answer: "cocoscout", open_sales: "1", shares_ticket_sales: "1", ticketing: { tiers: tiers, discounts: discounts }.to_json)

      expect(response).to redirect_to(manage_payments_contract_wizard_path(contract))
      expect(contract.who_sells_tickets).to eq("org")
      ticketing = contract.draft_ticketing
      expect(ticketing["tiers"].map { |tier| tier.values_at("name", "quantity") }).to eq([ [ "General", 60 ], [ "VIP", nil ] ])
      expect(Contract.ticketing_discounts(ticketing).map { |d| d["code"] }).to contain_exactly("FRIENDS", "VIPONLY")
      expect(contract.cocoscout_ticketing_mode).to eq("on_sale")
      expect(contract.tickets_answer.answer).to eq("cocoscout")
    end

    it "keeps sales closed when the switch is off" do
      save(tickets_answer: "cocoscout", open_sales: "0", ticketing: { tiers: tiers }.to_json)

      expect(contract.cocoscout_ticketing_mode).to eq("setup_only")
    end

    # Tim, 2026-12-06: "Don't allow us to not enable that on a contract".
    it "always shares ticket sales with the people on the contract: no switch, and nothing sent switches it off" do
      get manage_tickets_contract_wizard_path(contract)
      expect(response.body).not_to include('name="shares_ticket_sales"')
      expect(response.body).to include("how tickets are selling and who's coming for these nights.")

      contract.update_columns(shares_ticket_sales: false)
      save(tickets_answer: "cocoscout", open_sales: "1", shares_ticket_sales: "0", ticketing: { tiers: tiers }.to_json)
      expect(contract.shares_ticket_sales).to be(true)
    end

    it "won't continue without a tier while the organization requires tickets to be entered" do
      save(tickets_answer: "cocoscout", open_sales: "1", ticketing: { tiers: [] }.to_json)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Add at least one ticket tier to sell these nights on CocoScout.")
      expect(contract.tickets_answered?).to be(false)
    end

    it "continues without a tier when the organization doesn't require them, with sales closed" do
      org.update!(contracts_require_tickets: false)
      get manage_tickets_contract_wizard_path(contract)
      expect(response.body).to include("You can leave this empty and enter the tickets later in Ticketing.")

      save(tickets_answer: "cocoscout", open_sales: "1", ticketing: { tiers: [] }.to_json)

      expect(response).to redirect_to(manage_payments_contract_wizard_path(contract))
      expect(contract.tickets_answer.answer).to eq("cocoscout")
      expect(contract.cocoscout_ticketing_mode).to eq("setup_only") # nothing to sell yet

      get manage_review_contract_wizard_path(contract)
      expect(response.body).to include("the tickets are still to be entered in Ticketing")
    end

    it "starts an existing production's contract from that production's own answer and ticket tiers" do
      production = create(:production, organization: org, name: "Stargazers")
      ProductionTicketing.for(production).ticket_tiers.create!(name: "Balcony", price_cents: 1_500, quantity: 30)
      contract.update!(draft_data: { "link_production_id" => production.id })

      get manage_tickets_contract_wizard_path(contract)
      expect(response.body).to match(/name="tickets_answer"[^>]*value="cocoscout"[^>]*checked/)
      expect(response.body).to include("Balcony")

      production.update!(tickets_mode: "elsewhere", tickets_url: "https://www.eventbrite.com/e/77")
      get manage_tickets_contract_wizard_path(contract)
      expect(response.body).to match(/name="tickets_answer"[^>]*value="elsewhere"[^>]*checked/)
      expect(response.body).to include("https://www.eventbrite.com/e/77")
    end
  end

  context "with ticketing not enabled" do
    it "offers three answers, without On CocoScout, and refuses it if sent anyway" do
      get manage_tickets_contract_wizard_path(contract)

      expect(answers).to eq(%w[elsewhere contractor none])
      expect(response.body).not_to include("Add a ticket tier")

      save(tickets_answer: "cocoscout", ticketing: { tiers: tiers }.to_json)
      expect(response).to have_http_status(:unprocessable_content)
      expect(contract.tickets_answered?).to be(false)
      # A contract never switches the box office on.
      expect(TicketingProfile.for(org).enabled?).to be(false)
    end
  end

  it "needs an answer" do
    save(ticketing: {}.to_json)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("Choose where people get tickets for these nights.")
  end

  it "saves we sell them somewhere else with its link, and no tiers or codes" do
    save(tickets_answer: "elsewhere", elsewhere_url: "www.eventbrite.com/e/123", contractor_url: "https://example.com/theirs",
         ticketing: { tiers: tiers }.to_json)

    expect(response).to redirect_to(manage_payments_contract_wizard_path(contract))
    expect(contract.who_sells_tickets).to eq("org")
    expect(contract.cocoscout_ticketing_mode).to eq("none")
    expect(contract.outside_tickets_url).to eq("https://www.eventbrite.com/e/123")
    expect(contract.draft_ticketing["tiers"]).to eq([])
    expect(contract.draft_payment_config["contractor_tickets_url"]).to be_nil
  end

  it "saves the contractor sells them with their link, and no tickets with nothing" do
    save(tickets_answer: "contractor", contractor_url: "https://www.eventbrite.com/e/9", elsewhere_url: "https://example.com/ours")
    expect(contract.who_sells_tickets).to eq("contractor")
    expect(contract.outside_tickets_url).to eq("https://www.eventbrite.com/e/9")

    save(tickets_answer: "none")
    expect(contract.who_sells_tickets).to be_nil
    expect(contract.tickets_answer.answer).to eq("none")
    expect(contract.outside_tickets_url).to be_nil
  end

  it "holds the contract at Review when the seller changed after the deal was saved, until Financials is saved again" do
    save(tickets_answer: "contractor")
    post manage_payments_contract_wizard_path(contract),
         params: { payments: [].to_json, payment_structure: "revenue_share", payment_config: { "revenue_our_share" => 30 }.to_json }
    expect(contract.reload.deal_tickets_problem).to be_nil

    save(tickets_answer: "none")
    expect(contract.deal_tickets_problem).to include("A revenue share needs tickets")
    get manage_review_contract_wizard_path(contract)
    expect(response.body).to include("A revenue share needs tickets")

    save(tickets_answer: "elsewhere")
    expect(contract.deal_tickets_problem).to include("Save Financials again")
    post manage_payments_contract_wizard_path(contract),
         params: { payments: [].to_json, payment_structure: "revenue_share", payment_config: { "revenue_our_share" => 30 }.to_json }
    expect(contract.reload.deal_tickets_problem).to be_nil
  end

  it "normalizes a legacy single discount into the list" do
    contract.update_draft_step(:ticketing, {
      "tiers" => [ { "name" => "GA", "price" => 15 } ],
      "discount" => { "code" => "OLD", "amount" => 5, "amount_type" => "fixed", "applies_to" => "all" }
    })

    expect(Contract.ticketing_discounts(contract.draft_ticketing).map { |d| d["code"] }).to eq([ "OLD" ])
  end
end
