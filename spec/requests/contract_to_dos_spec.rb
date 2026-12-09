# frozen_string_literal: true

require "rails_helper"

# What a contract another organization wrote with someone needs from them
# NOW (ContractToDos; Tim, 2026-12-05: "a to do is something that has to be
# done right now", and the same things belong on Home): one list, shown on
# Home's Actions, on their organization's Contracts page, and on the
# contract's own page. A payment that isn't due yet is not a to-do.
RSpec.describe "Contract to-dos", type: :request do
  let(:password) { "Password123!" }
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user).tap { |p| user.update!(default_person: p) } }
  let!(:contractor) { create(:contractor, organization: venue, person: person, name: "It Left The Group Chat") }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "It Left The Group Chat") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let!(:location) { create(:location, organization: venue) }
  let(:night) { 1.month.from_now.in_time_zone(venue.time_zone).change(hour: 20, min: 0) }
  let!(:rental) { create(:space_rental, contract: contract, location: location, starts_at: night, ends_at: night + 2.hours) }
  let!(:show) { production.shows.create!(date_and_time: night, duration_minutes: 120, location: location, space_rental: rental) }

  def sign_in
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_welcome_path
  end

  def to_dos = ContractToDos.new(user: user, contracts: [ contract.reload ]).items

  it "has nothing to do, on Home or on the contract, while every payment is still ahead of its date" do
    create(:contract_payment, contract: contract, direction: "incoming", amount: 350, description: "Next month's event", due_date: Date.current + 30)
    sign_in

    expect(to_dos).to be_empty
    get manage_path
    expect(response.body).not_to include("Pay Stars and Garters")

    get manage_contract_with_you_path(contract)
    expect(response).to have_http_status(:ok)
    # The payment is in Payments, with its date and a way to pay it ahead: not a to-do.
    expect(response.body).not_to include("data-contract-to-do", "upcoming payment")
    expect(response.body).to include("Next month&#39;s event", "Pay now")
  end

  it "puts a payment that is due on Home, on Contracts, and on the contract's page, and leaves a later one out" do
    create(:contract_payment, contract: contract, direction: "incoming", amount: 50, description: "Rehearsal — #{(Date.current - 2).strftime('%b %-d, %Y')}", due_date: Date.current - 2)
    create(:contract_payment, contract: contract, direction: "incoming", amount: 350, description: "Next month's event", due_date: Date.current + 30)
    sign_in

    item = to_dos.sole
    expect(item).to have_attributes(kind: :pay, words: "Pay Stars and Garters $50.00 for It Left The Group Chat", topic: "Money")
    expect(item.detail).to eq("Rehearsal, was due #{(Date.current - 2).strftime('%b %-d, %Y')}.")

    get manage_path
    expect(response.body).to include("data-home-actions", "Pay Stars and Garters $50.00 for It Left The Group Chat")
    expect(response.body).not_to include("$350.00 for It Left The Group Chat")

    get manage_contracts_with_you_path
    expect(response.body).to include(%(data-to-do="pay"), "Pay $50.00", "Payment due")

    get manage_contract_with_you_path(contract)
    expect(response.body).to include("data-contract-to-do", %(data-to-do="pay"))
    expect(response.body.scan(%(data-to-do=)).size).to eq(1)
  end

  it "says on Home to connect a bank account when the contract pays them and they have none" do
    create(:contract_payment, contract: contract, direction: "outgoing", amount: 0, amount_tbd: true, description: "50% to them", due_date: Date.current + 30)
    sign_in

    # It is the organization's bank account, connected in the organization (Tim, 2026-12-08).
    home = ContractConnections.home_organization(contract.reload)
    expect(to_dos.map(&:kind)).to eq([ :bank ])
    get manage_path
    expect(response.body).to include("Connect a bank account for #{ERB::Util.html_escape(home.name)}", manage_contract_income_path)
    expect(response.body).not_to include(my_payments_setup_path)
    # Contracts says it once, in its panel, not again under To do.
    get manage_contracts_with_you_path
    expect(response.body).to include("Connect a bank account for #{ERB::Util.html_escape(home.name)}")
    expect(response.body).not_to include("data-contract-to-do", my_payments_setup_path)
  end

  it "puts the images and details an organization still requires on Home and on the contract's page" do
    production.asset_requests.create!(created_by: owner)
    sign_in

    expect(to_dos.map(&:kind)).to eq([ :assets ])
    get manage_path
    expect(response.body).to include("Add images and details for It Left The Group Chat")
    get manage_contract_with_you_path(contract)
    expect(response.body).to include(%(data-to-do="assets"), my_contract_assets_path(contract))
  end

  it "asks for ticket sales only once a date they sell tickets for has happened" do
    contract.update!(draft_data: { "payment_structure" => "revenue_share",
                                   "payment_config" => { "who_sells_tickets" => "contractor", "revenue_our_share" => "50", "revenue_their_share" => "50" } })
    expect(contract.reload.pending_sales_report?).to be(true)
    # The only date is a month away: nothing to report yet.
    expect(to_dos).to be_empty

    show.update_columns(date_and_time: 2.days.ago)
    item = to_dos.sole
    expect(item).to have_attributes(kind: :report_sales, words: "Report ticket sales for It Left The Group Chat")
    expect(item.detail).to include("Not reported yet: #{2.days.ago.strftime('%b %-d')}.")

    # Not for a contract that is finished: it was settled some other way.
    contract.update_columns(status: "completed")
    expect(to_dos).to be_empty
    contract.update_columns(status: "active")

    show.create_show_financials!(revenue_type: "ticket_sales", ticket_count: 10, ticket_revenue: 200, data_confirmed: true)
    expect(to_dos).to be_empty
  end

  it "names an amendment that is out for their signature" do
    contract.update!(signing_mode: :esign, signing_state: :out_for_signature, signing_token: SecureRandom.urlsafe_base64(24))
    expect(to_dos.sole).to have_attributes(kind: :sign, words: "Review and sign It Left The Group Chat", button: "Review and sign")

    allow_any_instance_of(Contract).to receive(:amendment_pending?).and_return(true)
    expect(to_dos.sole.words).to eq("Review and sign the amendment to It Left The Group Chat")
  end

  it "says the day a signature request stops working" do
    contract.update!(signing_mode: :esign, signing_state: :awaiting_send)
    contract.cut_version!(requires_signature: true)
    contract.send_for_signature!
    due = contract.reload.current_version.signature_due_at

    expect(to_dos.sole.detail).to include("Sign by #{due.in_time_zone(venue.time_zone).strftime('%A, %B %-d')}: the link stops working after that.")
  end

  it "is one line for a contract with several payments due, going to the contract's page" do
    create(:contract_payment, contract: contract, direction: "incoming", amount: 50, description: "Rehearsal", due_date: Date.current - 9)
    create(:contract_payment, contract: contract, direction: "incoming", amount: 70, description: "Booth Tech", due_date: Date.current - 2)

    item = to_dos.sole
    expect(item).to have_attributes(kind: :pay, words: "Pay Stars and Garters $120.00 for It Left The Group Chat", button: "See what is due")
    expect(item.detail).to eq("2 payments are due, the oldest since #{(Date.current - 9).strftime('%b %-d, %Y')}.")
    expect(item.path).to eq(my_contract_path(contract))
  end

  it "says when their bank sent a payment back, until it goes out again" do
    payment = create(:contract_payment, contract: contract, direction: "outgoing", amount: 90, description: "50% to them", due_date: Date.current - 5, status: "paid", paid_date: Date.current - 3)
    person.update!(stripe_account_id: "acct_x", payouts_enabled: true)
    batch = create(:payout_batch, organization: venue)
    item = PayoutBatchItem.create!(payout_batch: batch, payee: person, amount_cents: 90_00, status: "returned")
    contribution = PayoutContribution.create!(payout_batch_item: item, payout_batch: batch, payee: person, source: payment, amount_cents: 90_00,
                                              label: "50% to them", category: PayoutLedgerEntry::CATEGORIES.first)

    todo = to_dos.find { |row| row.kind == :returned }
    expect(todo).to have_attributes(words: "A $90.00 payment from Stars and Garters was returned by your bank", path: my_payments_path)

    contribution.destroy!
    expect(to_dos.map(&:kind)).not_to include(:returned)
  end

  it "is the contractor's: someone who only manages their organization has none of the money or signing to-dos" do
    create(:contract_payment, contract: contract, direction: "incoming", amount: 50, description: "Rehearsal", due_date: Date.current - 2)
    sign_in
    partner = create(:user)
    create(:person, user: partner)
    theirs = Organization.find_by!(owner: user)
    OrganizationRole.create!(user: partner, organization: theirs, company_role: "manager")

    expect(ContractToDos.in_organization(partner, theirs).items).to be_empty
    expect(ContractToDos.in_organization(user, theirs).items.map(&:kind)).to eq([ :pay ])
  end
end
