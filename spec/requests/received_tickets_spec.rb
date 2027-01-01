# frozen_string_literal: true

require "rails_helper"

# 1.7: tickets someone transferred to a person show where that person is
# looked up: in the patron's history, and on Your account once the email is
# proved.
RSpec.describe "Tickets received by transfer", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Winter Follies") }
  let(:show) { create(:show, production: production, date_and_time: 3.days.from_now) }
  let(:listing) { create(:ticket_listing, organization: org, show: show) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }
  let(:order) do
    made = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
    made.update!(buyer_name: "Maya Ellis", buyer_email: "maya@example.com")
    TicketOrderSettlement.settle!(made)
    made.reload
  end
  let!(:transfer) do
    TicketTransferTemplates.ensure!
    made = TicketTransfers.transfer!(order.tickets.order(:id).first, name: "Priya Raman", email: "priya@example.com", deliver: false)
    perform_enqueued_jobs { TicketTransfers.deliver!(made.token) }
    made.reload
  end

  it "is in the patron's history, with no amount, and says when it was taken back" do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    priya = Patrons.find(org, "priya@example.com")
    get manage_patron_path(priya)
    expect(response.body).to include("Received 1 ticket to", "Transferred by Maya Ellis", "Open the order")

    TicketTransfers.take_back!(transfer, by: owner)
    get manage_patron_path(priya)
    expect(response.body).to include("taken back")
  end

  it "moves to the patron that stays when two are merged" do
    priya = Patrons.find(org, "priya@example.com")
    other = Patrons.attach!(org, email: "priya.raman@example.com", name: "Priya Raman")
    Patrons.merge!(other, priya)
    expect(other.ticket_transfers.count).to eq(1)
  end

  it "is on Your account for the email it was sent to, opening the holder's own tickets" do
    code = "482913"
    org.ticket_buyer_verifications.create!(email: "priya@example.com", code_digest: TicketBuyerVerification.digest(code), expires_at: 10.minutes.from_now)
    post tickets_account_verify_path(org: "starsandgarters"), params: { email: "priya@example.com", code: code }
    get tickets_account_path(org: "starsandgarters")
    expect(response.body).to include("1 ticket, transferred by Maya Ellis", tickets_transferred_path(token: transfer.token))
    expect(response.body).not_to include("You have no tickets for a coming date.")
  end
end
