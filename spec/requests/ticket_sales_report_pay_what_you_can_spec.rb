# frozen_string_literal: true

require "rails_helper"

# Pay what you can in the reports (Tim, 2026-12-19): every type has an
# average paid, and the Pay what you can ticket says what people chose, the
# least, the most, and the middle, and how many covered the fees.
RSpec.describe TicketSalesReport, type: :request do
  let(:password) { "Password123!" }
  let(:manager) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, owner: manager) }
  let(:production) { create(:production, organization: org, name: "Hamlet in the Park") }
  let(:this_month) { Time.zone.local(Date.current.year, Date.current.month, 1, 9) }
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: this_month + 20.days)) }
  let!(:tier) { listing.ticket_tiers.create!(name: "Pay what you can", pricing: "pay_what_you_can", price_cents: 500, quantity: 50) }

  before do
    TicketingProfile.for(org).update!(enabled: true, pwyc_enabled: true)
    create(:organization_role, :manager, organization: org, user: manager)
  end

  def buy(count, cents, covered: nil, at: this_month.change(hour: 12))
    travel_to(at) do
      order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => count.to_s }, amount_cents: cents)
      TicketCheckout.choose_fees!(order, covered) unless covered.nil?
      order.reload.update!(buyer_name: "Avery", buyer_email: "avery-#{order.id}@example.com")
      TicketOrderSettlement.settle!(order, payment_intent_id: "pi_#{order.id}", charge_id: "ch_#{order.id}")
      order
    end
  end

  it "adds up what people chose, with the average, the spread, and who covered the fees" do
    buy(2, 1_000, covered: false)
    buy(1, 2_000, covered: true)
    buy(1, 3_700, covered: false)
    report = described_class.new(org, from: this_month.to_date, to: this_month.to_date.end_of_month)

    row = report.by_type.sole
    expect([ row.tickets, row.average_cents, row.pay_what_you_can ]).to eq([ 4, 1_925, true ])
    choices = report.pwyc_choices
    expect(choices.chose).to eq([ [ 1_000, 2 ], [ 2_000, 1 ], [ 3_000, 0 ], [ :another, 1 ] ])
    expect([ choices.least_cents, choices.most_cents, choices.median_cents, choices.covered_orders, choices.minimums ]).to eq([ 1_000, 3_700, 1_500, 1, [ 500 ] ])
  end

  it "shows Average paid for every type, and What people chose on the page" do
    buy(2, 1_000, covered: false)
    travel_to(this_month + 2.days) do
      post handle_signin_path, params: { email_address: manager.email_address, password: password }
      get manage_report_ticket_sales_by_type_path(period: "this_month")
    end
    page = Nokogiri::HTML(response.body)
    expect(page.css("th").map { |th| th.text.squish }).to include("Average paid")
    expect(page.at_css("[data-pwyc-choices]").text.squish).to include("What people chose", "$10 2", "Another amount 0", "The least paid was $10.00")
    expect(response.body).to include("Average paid, Pay what you can", "Minimum $5.00")
  end
end
