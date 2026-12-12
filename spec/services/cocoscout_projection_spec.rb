# frozen_string_literal: true

require "rails_helper"

# The Projections tab's starting point (superadmin Finances), read off Month
# by month and the bills on Costs. The projecting itself is
# spec/javascript/cocoscout_projection.test.mjs.
RSpec.describe CocoScoutProjection do
  let(:seller) { create(:organization, name: "Stars & Garters") }

  around { |example| travel_to(Time.zone.local(2026, 12, 12, 12)) { example.run } }

  def earn(month, cents, type: "subscription", organization: nil, day: 15, **source)
    CocoScoutLedgerEntry.create!(entry_type: type, amount_cents: cents, occurred_at: Time.zone.local(2026, month, day), organization: organization, **source)
  end

  def amazon(month, breakdown, total: 13_513)
    CompanyExpense.create!(vendor: "Amazon", category: "hosting", bill_total_cents: total, period_month: Date.new(2026, month, 1),
                           breakdown: breakdown, confirmed_at: Time.current)
  end

  before do
    earn(8, 22_180)
    earn(9, 18_500)
    earn(10, 54_506)
    # November: 389 tickets' fees and their card processing, a Pro bill, and Stripe's processing on the tickets.
    earn(11, 19_450, type: "ticket_fee", organization: seller)
    earn(11, 30_792, type: "ticket_processing", organization: seller)
    earn(11, 2_900, type: "subscription", organization: seller)
    earn(11, -30_609, type: "processing_cost", source_type: "TicketOrder", source_id: 1)
    # December so far.
    earn(12, 24_250, day: 5)
  end

  subject(:projection) { described_class.new }

  it "starts from the last full month as Month by month ended it, and the total since we started" do
    expect(projection.base[:month]).to eq(Date.new(2026, 11, 1))
    expect(projection.first_month).to eq(Date.new(2026, 12, 1))
    expect(projection.earned_cents).to eq(19_450 + 30_792 + 2_900)
    expect(projection.stripe_cents).to eq(30_609)
    expect(projection.stripe_share).to be_within(0.0001).of(30_609.0 / 53_142)
    # Month by month's own total, less December so far.
    expect(projection.behind_cents).to eq(CocoScoutFinances.monthly.reject { |row| row[:partial] }.sum { |row| row[:kept_cents] })
    expect(projection.to_config[:current]).to eq(month: "2026-12-01", earned: 24_250)
  end

  it "measures recent growth as dollars per month, and a percentage only when every month earned something" do
    three = projection.recent(3)
    expect(three).to include(months: 3, from: Date.new(2026, 9, 1), to: Date.new(2026, 11, 1))
    expect(three[:dollars_cents]).to eq(((53_142 - 22_180) / 3.0).round)
    expect(three[:percent]).to be_within(0.0001).of([ 18_500.0 / 22_180, 54_506.0 / 18_500, 53_142.0 / 54_506 ].sum { |r| r - 1 } / 3)

    # Six months reaches back into July, which earned nothing.
    expect(projection.recent(6)[:percent]).to be_nil
    expect(projection.recent(6)[:dollars_cents]).to eq((53_142 / 6.0).round)
  end

  it "counts new Pro members from what Pro costs and the tickets sellers sold, leaving App Review out" do
    demo = create(:organization, name: "Lantern Street Players (App Review)", owner: create(:user, email_address: "stage.manager@demo.cocoscout.com"))
    earn(11, 50, type: "ticket_fee", organization: demo)

    expect(projection.ticket_sellers).to eq([ seller ])
    expect(projection.tickets).to eq(390)
    expect(projection.tickets_per_seller).to eq(390)
    expect(projection.processing_in_per_ticket).to eq((30_792 / 390.0).round(2))
    expect(projection.processing_out_per_ticket).to eq((30_609 / 390.0).round(2))
    expect(projection.pro_stripe_share).to eq(0.0)
    expect(projection.to_config[:defaults]).to include(members: 0, tickets: 390, pro: SubscriptionPlan::PRO_MONTHLY_CENTS, fee: TicketPricing::PLATFORM_FEE_CENTS)
  end

  it "prices one more server from the compute lines on Amazon's latest bill, shared among the servers deploy.yml lists" do
    amazon(10, [ [ "Amazon Elastic Compute Cloud", 9_999 ] ])
    amazon(11, [ [ "Savings Plans for AWS Compute usage", 5_009 ], [ "Amazon Elastic Compute Cloud", 552 ],
                 [ "Amazon Relational Database Service", 2_591 ], [ "Amazon EC2 Container Registry (ECR)", 8 ] ])
    deploy = Tempfile.new([ "deploy", ".yml" ])
    deploy.write({ "servers" => { "web" => { "hosts" => %w[web1 web2] }, "job" => { "hosts" => %w[jobs] } } }.to_yaml)
    deploy.flush

    projection = described_class.new(deploy_file: deploy.path)
    expect(projection.amazon_bill.period_month).to eq(Date.new(2026, 11, 1))
    expect(projection.compute_cents).to eq(5_561)
    expect(projection.servers).to eq(3)
    expect(projection.server_cost_cents).to eq(1_854)
    expect(projection.building_lines).to eq([ [ "Amazon", 13_513 ] ])
    expect(projection.to_config[:defaults]).to include(server: 1_854, fixed: 13_513)
  ensure
    deploy&.close!
  end

  it "starts a server at $0.00 when no bill says what servers cost, or the servers can't be counted" do
    expect(projection.server_cost_cents).to eq(0)
    amazon(11, [ [ "Amazon Elastic Compute Cloud", 552 ] ])
    expect(described_class.new(deploy_file: Rails.root.join("tmp/no-such-deploy.yml")).server_cost_cents).to eq(0)
  end
end
