# frozen_string_literal: true

require "rails_helper"

RSpec.describe "My::Contracts", type: :request do
  let(:password) { "Password123!" }
  let(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, email: user.email_address) }
  let(:org) { create(:organization, :pro) }
  let(:contractor) { create(:contractor, organization: org, person: person, email: person.email) }
  let!(:contract) { create(:contract, :active, organization: org, contractor: contractor, contractor_name: "Sound Co") }
  let!(:payment) { create(:contract_payment, :outgoing, contract: contract, amount: 300, description: "First payment") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: password } }

  it "lists the contracts the signed-in person holds as a contractor" do
    get my_contracts_path
    expect(response).to have_http_status(:ok)
    # One row per contract, opening a page of its own (Tim, 2026-12-05).
    expect(response.body).to include("My Contracts").and include(%(data-contract-row="#{contract.id}")).and include(my_contract_path(contract))
    expect(response.body).not_to include("First payment")

    get my_contract_path(contract)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("First payment").and include("What this contract pays you")
  end

  it "sends them back to the list for a contract that isn't theirs" do
    other = create(:contract, :active, organization: org, contractor: create(:contractor, organization: org, person: create(:person), email: "elsewhere@example.com"))
    get my_contract_path(other)
    expect(response).to redirect_to(my_contracts_path)
  end

  it "renders a full-summary modal on the contract's page" do
    get my_contract_path(contract)
    # "Read the contract" is the trigger that opens the modal.
    expect(response.body).to include("contract-modal-#{contract.id}")
    expect(response.body).to include(%(data-modal-id="contract-modal-#{contract.id}"))
    # Modal frames the payment from the contractor's point of view — "we" is the
    # org they're looking at, named, not an abstract "we".
    expect(response.body).to include("#{org.name} pays you")
    expect(response.body).not_to include("What we pay you")
    expect(response.body).to include(org.name)
  end

  it "prompts to connect a bank when the person can't receive payouts yet, saying who pays" do
    get my_contracts_path
    expect(response.body).to include("Connect a bank account for your contract payments").and include("What #{org.name} pays you under your contract")
  end

  it "doesn't ask for a bank when no contract has anything to pay them" do
    payment.update!(status: "cancelled")
    get my_contracts_path
    expect(response.body).not_to include("Connect a bank account for your contract payments")
  end

  it "gives each contract on one production a row of its own" do
    production = create(:production, organization: org, name: "Spring Revue")
    create(:contract, :active, organization: org, contractor: contractor, production: production)
    create(:contract, :active, organization: org, contractor: contractor, production: production)

    get my_contracts_path
    # These two land in an organization made for the contractor, whose
    # Contracts page is the same list.
    follow_redirect! if response.redirect?
    expect(response.body).to include("Spring Revue")
    expect(response.body.scan("data-contract-row=").size).to eq(3)
  end

  describe "money they owe" do
    let!(:rental_contract) do
      create(:contract, :active, organization: org, contractor: contractor,
             contract_start_date: 2.weeks.ago.to_date, contract_end_date: 6.weeks.from_now.to_date,
             draft_data: {
               "payment_structure" => "per_event",
               "payment_config" => { "per_event_amount" => 50, "per_event_direction" => "incoming", "per_event_timing" => "per_event" }
             })
    end
    let!(:past_due) do
      create(:contract_payment, contract: rental_contract, direction: "incoming", amount: 50,
                                description: "Aug 19 event", due_date: 1.day.ago.to_date)
    end
    let!(:future_one) do
      create(:contract_payment, contract: rental_contract, direction: "incoming", amount: 50,
                                description: "Next week event", due_date: 1.week.from_now.to_date)
    end
    let!(:future_two) do
      create(:contract_payment, contract: rental_contract, direction: "incoming", amount: 50,
                                description: "Fortnight event", due_date: 2.weeks.from_now.to_date)
    end

    it "leads with what's already due, and leaves what isn't due yet to Payments" do
      get my_contracts_path

      body = response.body
      # The list says what is due now: a box, a badge on the row, and a row
      # under To do with the way to pay it.
      expect(body).to include("$50.00 is due now").and include("Payment due").and include("Pay #{ERB::Util.html_escape(org.name)} $50.00 for")
      expect(body).not_to include("You owe $150")

      # A payment still ahead of its date is not a to-do (Tim, 2026-12-05):
      # it is in Payments on the contract's page, where it can be paid ahead.
      get my_contract_path(rental_contract)
      body = response.body
      expect(body.scan("data-to-do=").size).to eq(1)
      expect(body).not_to include("upcoming payments", "scheduled")
      expect(body).to include("Next week event", "Fortnight event")
      expect(body.scan(">Pay now<").size).to eq(3)
    end

    it "says what the contract IS, not just its dates" do
      get my_contracts_path

      expect(response.body).to include("You pay #{ERB::Util.html_escape(org.name)} $50 per event, paid event by event")
    end

    it "names what a rental contract books" do
      location = create(:location, organization: org, name: "Stars &amp; Garters Bar".gsub("&amp;", "&"))
      space = location.location_spaces.create!(name: "The Parlor")
      create(:space_rental, contract: rental_contract, location: location, location_space: space,
                            starts_at: 1.week.from_now.change(hour: 19))

      get my_contract_path(rental_contract)
      expect(response.body).to include("The Parlor at #{ERB::Util.html_escape(location.name)} · 1 booking")
    end
  end

  it "doesn't show contracts belonging to a different person" do
    other = create(:contractor, organization: org, person: create(:person), email: "other@example.com")
    create(:contract, :active, organization: org, contractor: other, contractor_name: "Other Co")
    get my_contracts_path
    expect(response.body).not_to include("Other Co")
  end
end
