# frozen_string_literal: true

require "rails_helper"

# Contract pay goes to the contractor's organization (Tim, 2026-12-08:
# "Stars and Garters has a contract with Babs Comedy Club. Not with Emily.").
# Work pay goes to the person's bank account; what a contract pays goes to
# the organization the contract lives in: into its CocoScout balance on
# Pro, and otherwise into the bank account the contractor already has for
# their own pay, with nothing more to set up. Its bank account is asked
# for, and its payments are listed, in that organization and never on My
# Payments. landing: false, so the spec makes the connection itself.
RSpec.describe "Contract pay goes to the contractor's organization", type: :request, landing: false do
  let(:password) { "Password123!" }
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:location) { create(:location, organization: venue) }
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, name: "Thea Example").tap { |p| user.update!(default_person: p) } }
  # The contractor's own organization, on the Producer plan: no balance.
  let!(:theirs) { create(:organization, owner: user, name: "Thea and Company") }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "Thea Example") }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "The Holly Problem") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let(:night) { 3.weeks.from_now.in_time_zone(venue.time_zone).change(hour: 20, min: 0) }
  let!(:rental) { contract.space_rentals.create!(location: location, starts_at: night, ends_at: night + 2.hours, confirmed: true) }
  let!(:contract_show) { production.shows.create!(date_and_time: night, duration_minutes: 120, location: location, space_rental: rental) }
  let!(:their_production) { create(:production, organization: theirs, name: "The Holly Problem") }
  let!(:connection) do
    request = ContractConnections.request!(contract: contract, user: user, organization: theirs, production: their_production)
    ContractConnections.accept!(request, user: owner)
  end
  let!(:payment) do
    create(:contract_payment, contract: contract, show: contract_show, direction: "outgoing", amount: 825.00,
                              due_date: Date.current + 30, description: "Their share")
  end

  before { create(:organization_role, :manager, user: user, organization: theirs) }

  def sign_in
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_welcome_path
    post set_organization_path(id: theirs.id)
  end

  def bank!
    person.update!(stripe_account_id: "acct_thea", payouts_enabled: true, stripe_account_status: "enabled")
  end

  def pro!
    theirs.update!(comped_indefinitely: true, started_sections: OpenSections::SECTIONS.map(&:to_s), balance_pooled_at: Time.current)
  end

  describe "without a balance and without a bank account" do
    it "requests a bank account for the organization, inside the organization, and never sends anyone to My Payments" do
      sign_in

      get manage_path
      expect(response.body).to include("Connect a bank account for Thea and Company", manage_contract_income_path)
      expect(response.body).not_to include("Connect a bank account for your contract payments", my_payments_setup_path)

      get manage_contracts_with_you_path
      expect(response.body).to include("Connect a bank account for Thea and Company")
        .and include("What Stars and Garters pays under its contract with Thea and Company is deposited in a bank account")
      expect(response.body).not_to include(my_payments_setup_path)

      # Its Money page is where it is connected: the button starts bank setup and comes back here.
      get manage_contract_income_path
      panel = Nokogiri::HTML(response.body).at_css("[data-alert-panel]")
      expect(panel.text.squish).to include("Connect a bank account for Thea and Company", "so one is all you need")
      expect(panel.at_css("form")["action"]).to eq(my_payments_connect_bank_path(return_to: manage_contract_income_path))
    end

    it "gives the same item from My a button that goes into the organization first" do
      item = ContractToDos.for_person(user).items.find { |row| row.kind == :bank }
      expect(item).to have_attributes(words: "Connect a bank account for Thea and Company", http_method: :post,
                                      path: set_organization_path(id: theirs.id, return_to: manage_contract_income_path))
      here = ContractToDos.in_organization(user, theirs).items.find { |row| row.kind == :bank }
      expect(here).to have_attributes(path: manage_contract_income_path, http_method: nil)
    end

    it "brings bank setup back to the organization's page it started from, and nowhere outside Manage" do
      sign_in
      links = []
      allow_any_instance_of(StripeConnectService).to receive(:onboarding_link) do |_service, **urls|
        links << urls
        "https://connect.stripe.com/setup/abc"
      end
      back = { return_to: manage_contract_income_path }

      post my_payments_connect_bank_path(back)
      expect(links.last).to eq(return_url: my_payments_connect_return_url(back), refresh_url: my_payments_connect_refresh_url(back))
      post my_payments_connect_bank_path(return_to: "https://elsewhere.example/manage")
      expect(links.last).to eq(return_url: my_payments_connect_return_url, refresh_url: my_payments_connect_refresh_url)

      allow_any_instance_of(StripeConnectService).to receive(:sync_account) { bank! && person }
      get my_payments_connect_return_path(back)
      expect(response).to redirect_to(manage_contract_income_path)
      get my_payments_connect_return_path(return_to: "//elsewhere.example")
      expect(response).to redirect_to(my_payments_setup_path)
    end
  end

  describe "without a balance, with the bank account the contractor already has" do
    before { bank! }

    it "has nothing to set up: the payment is deposited there, and the organization's Money says so" do
      sign_in
      expect(ContractToDos.for_person(user).items.map(&:kind)).not_to include(:bank)

      get manage_contract_income_path
      box = Nokogiri::HTML(response.body).at_css('[data-paid-into="bank"]')
      expect(box.text.squish).to include("Where Thea and Company is paid", "Thea Example's bank account", "There is nothing more to set up.")
      expect(response.body).to include("payments are deposited in Thea Example&#39;s bank account.")
      expect(response.body).not_to include("Connect a bank account", "Change where payments go")

      payment.update!(due_date: Date.current)
      batch = ContractorPayoutRunService.add_contract_payment!(payment, added_by: owner).batch
      expect(batch.items.sole).to have_attributes(payee: person, amount_cents: 82_500)
    end

    it "keeps the contract's payments off My Payments, which points to the organization's Money" do
      sign_in
      expect(MyPaymentsSummary.new(person).contract_groups).to be_empty
      expect(MyPaymentsSummary.new(person).contract_homes).to eq([ [ theirs, [ "Stars and Garters" ] ] ])

      get my_payments_path
      home = Nokogiri::HTML(response.body).at_css("[data-contract-home='#{theirs.id}']")
      expect(home.text.squish).to include("Thea and Company's contract payments", "What Stars and Garters pays under its contract with Thea and Company is listed in Thea and Company's Money",
                                          "It is deposited in your bank account, so each payment also appears here once it is on a payout run.")
      expect(home.at_css("form")["action"]).to eq(set_organization_path(id: theirs.id, return_to: manage_contract_income_path))
      expect(response.body).not_to include("Add your bank so your contract payments can be sent", "Their share")
    end
  end

  describe "with a balance (Pro)" do
    before { pro! }

    it "pays into the balance, shows it on the organization's Money, and requests no bank account" do
      sign_in
      expect(ContractToDos.for_person(user).items.map(&:kind)).not_to include(:bank)
      OrgCashEntry.post!(organization: theirs, entry_type: "opening_balance", amount_cents: 82_500, occurred_at: 1.day.ago)

      get manage_contract_income_path
      box = Nokogiri::HTML(response.body).at_css('[data-paid-into="balance"]')
      expect(box.text.squish).to include("Thea and Company's CocoScout balance", "you are notified each time", "$825.00", "available now")
      expect(box.at_css("a")["href"]).to eq(manage_ticket_balance_path)
      expect(response.body).not_to include("Connect a bank account for")

      # My Payments says the money is not coming to a bank account of theirs.
      get my_payments_path
      expect(Nokogiri::HTML(response.body).at_css("[data-contract-home='#{theirs.id}']").text.squish)
        .to include("It is paid into Thea and Company's CocoScout balance, not your bank account.")
    end

    it "withdraws to the bank account the owner already has when the organization has none of its own, and says whose it is" do
      bank!
      expect(theirs.withdrawal_account).to eq(person)
      OrgCashEntry.post!(organization: theirs, entry_type: "opening_balance", amount_cents: 82_500, occurred_at: 1.day.ago)
      allow(Stripe::Transfer).to receive(:create).and_return(double("transfer", id: "tr_w"))
      sign_in

      get manage_ticket_balance_path
      expect(response.body).to include("It goes to Thea Example&#39;s bank account").and include("Use a separate bank account for Thea and Company")

      withdrawal = BalanceWithdrawalService.withdraw!(theirs, amount_cents: 50_000, by: user)
      expect(Stripe::Transfer).to have_received(:create).with(hash_including(amount: 50_000, destination: "acct_thea"), anything)
      expect(withdrawal).to have_attributes(status: "sent", to_person: person)
      get manage_ticket_balance_path
      expect(response.body).to include("To Thea Example&#39;s bank account")
      # The separate one stays on offer with nothing left to withdraw.
      BalanceWithdrawalService.withdraw!(theirs, amount_cents: 32_500, by: user)
      get manage_ticket_balance_path
      expect(response.body).to include("Nothing is available to withdraw right now.", "Use a separate bank account for Thea and Company")

      # A bank account of the organization's own wins once it has one.
      theirs.update!(stripe_account_id: "acct_company", payouts_enabled: true, stripe_account_status: "enabled")
      expect(theirs.withdrawal_account).to eq(theirs)
    end

    it "offers the owner their own bank account or a separate one when neither is connected" do
      sign_in
      expect(theirs.withdrawal_account).to be_nil
      get manage_ticket_balance_path
      buttons = Nokogiri::HTML(response.body).css("[data-withdraw-connect] form")
      expect(buttons.map { |form| form["action"] }).to eq([ my_payments_connect_bank_path(return_to: manage_ticket_balance_path),
                                                            manage_course_settings_connect_path(return_to: manage_ticket_balance_path) ])
      expect(response.body).to include("It goes to the bank account you connect")
      expect(response.body).not_to include("your organization&#39;s connected bank")
      expect { BalanceWithdrawalService.withdraw!(theirs, amount_cents: 100) }.to raise_error(BalanceWithdrawalService::Error, /Connect a bank account first/)
    end
  end
end
