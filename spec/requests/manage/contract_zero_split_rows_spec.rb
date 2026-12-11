# frozen_string_literal: true

require "rails_helper"

# A split of a night that sold nothing settles at $0, whichever way it faces
# (Tim, 2026-12-11: Dan Feltey's Dec 5 read "Payout overdue" after the day was
# settled). The row says it's settled: nothing to collect, nothing to pay, no
# Collect button, and no overdue wash.
RSpec.describe "Manage::Contracts rows for a split that came to $0", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, production_type: "third_party") }
  let!(:contract) { create(:contract, :active, :revenue_share_per_event, organization: org, production: production) }
  let!(:show) { create(:show, production: production, date_and_time: 1.week.ago) }

  before do
    create(:show_financials, show: show, ticket_count: 0, ticket_revenue: 0, expenses: 0, data_confirmed: true)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  it "shows a split they owe us as settled, with nothing to collect" do
    payment = create(:contract_payment, contract: contract, show: show, direction: "incoming", amount: 0, amount_tbd: false,
                                        description: "80% to us", due_date: 1.week.ago.to_date)

    get manage_contract_path(contract)

    expect(response).to have_http_status(:ok)
    html = response.body.gsub(/\s+/, " ")
    expect(html).to include("No ticket sales, so there is nothing to collect")
    # Its title links to it; there's no Collect button beside it.
    expect(html.scan(%("#{manage_money_incoming_payment_path(payment)}")).size).to eq(1)
    expect(html).not_to include("bg-pink-50 border-pink-300")
    expect(html).not_to match(/(day|week|month)s? overdue/)
  end

  it "shows a split we owe them as settled, with no share to pay" do
    create(:contract_payment, contract: contract, show: show, direction: "outgoing", amount: 0, amount_tbd: false,
                              description: "20% to them", due_date: 1.week.ago.to_date)

    get manage_contract_path(contract)

    expect(response).to have_http_status(:ok)
    html = response.body.gsub(/\s+/, " ")
    expect(html).to include("No ticket sales, so there is no share to pay")
    expect(html).not_to include("bg-pink-50 border-pink-300")
    expect(html).not_to match(/(day|week|month)s? overdue/)
  end
end
