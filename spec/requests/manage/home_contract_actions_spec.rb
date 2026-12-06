# frozen_string_literal: true

require "rails_helper"

# Home's Actions for the organization that WROTE a contract (Tim, 2026-12-05:
# "Requests to answer", "Comp requests", "Contracts to send", "Bills,
# overdue, sales tax"): things that were on Contracts, on a date's ticket
# page, and on Money, and not on Home.
RSpec.describe "Home's Actions for what an organization's own contracts and money are waiting on", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Stars & Garters") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, production_type: "third_party", name: "Laugh-Along, Live!") }
  let!(:contractor_user) { create(:user) }
  let!(:contractor_person) { create(:person, user: contractor_user) }
  let!(:contractor) { create(:contractor, organization: org, person: contractor_person, name: "Dana Whitfield") }
  let!(:contract) do
    create(:contract, :active, organization: org, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let(:night) { 3.weeks.from_now.in_time_zone(org.time_zone).change(hour: 20, min: 0) }
  let!(:show) { create(:show, production: production, date_and_time: night, duration_minutes: 90) }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def actions
    get manage_path
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).at_css("[data-home-actions]")&.text.to_s.squish
  end

  it "has none of them when nothing is waiting" do
    expect(actions).not_to include("ready to send", "waiting for your answer", "past due", "overdue to you", "sales tax")
  end

  it "says a contract is signed and ready to send, and when its signature request ran out" do
    draft = create(:contract, organization: org, production: production, contractor: contractor, contractor_name: "Dana Whitfield",
                              signing_mode: :esign, signing_state: :awaiting_send)
    expect(actions).to include("Laugh-Along, Live! is signed and ready to send to Dana Whitfield")

    draft.cut_version!(requires_signature: true)
    draft.send_for_signature!
    expect(actions).not_to include("ready to send")
    draft.expire_signature_request!
    expect(actions).to include("Laugh-Along, Live!: the signature request ran out. Send it again")
  end

  it "says a contractor's date request is waiting for an answer" do
    ContractDateRequests.ask!(contract: contract, user: contractor_user, show: show, kind: "cancel")
    expect(actions).to include("Dana Whitfield is waiting for your answer to the request to cancel")
  end

  it "says a request for more comps is waiting" do
    listing = create(:ticket_listing, show: show)
    CompRequest.create!(organization: org, ticket_listing: listing, requested_by: contractor_user, side: "contract", quantity: 4, status: "waiting")
    expect(actions).to include("A request for 4 more comps is waiting for your answer")
    expect(response.body).to include(manage_ticket_listing_path(listing))
  end

  it "says bills are past due, and not ones still ahead of their date" do
    org.bills.create!(vendor_name: "Rent", amount_cents: 200_000, issued_on: Date.current - 3, due_on: Date.current + 4, category_key: "venue")
    expect(actions).not_to include("past due")

    org.bills.create!(vendor_name: "Insurance Co.", amount_cents: 80_000, issued_on: Date.current - 40, due_on: Date.current - 10, category_key: "insurance")
    expect(actions).to include("$800.00 in bills past due")
  end

  it "says a payment is overdue to the organization" do
    create(:contract_payment, contract: contract, direction: "incoming", amount: 125, description: "Rent", due_date: Date.current - 6)
    expect(actions).to include("$125.00 overdue to you")
  end

  it "says sales tax returns are waiting to be filed" do
    waiting = Struct.new(:period_label, :to_pay_cents, :due_on) { def late? = true }.new("October 2026", 53_366, Date.new(2026, 11, 20))
    allow_any_instance_of(SalesTaxReturns).to receive(:taxes).and_return([ :sales_tax ])
    allow_any_instance_of(SalesTaxReturns).to receive(:to_file).and_return([ waiting ])
    expect(actions).to include("1 sales tax return to file", "October 2026, $533.66, was due November 20.")
  end
end
