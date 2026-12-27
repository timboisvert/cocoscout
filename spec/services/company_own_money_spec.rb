# frozen_string_literal: true

require "rails_helper"

# How much of what's in Stripe is CocoScout's own (Tim, 2026-12-27), from the
# figures Finances already works out.
RSpec.describe CompanyOwnMoney do
  let(:organization) { create(:organization) }
  let(:last_month) { Date.current.prev_month.beginning_of_month }

  def check_row(stripe:, held:, ours:, difference: 0, **details)
    PlatformReconciliation.create!(checked_at: Time.current, checked_on: Date.current, stripe_balance_cents: stripe, held_for_orgs_cents: held,
                                   cocoscout_cents: ours, imported_net_cents: stripe, difference_cents: difference,
                                   details: { "stripe_available_cents" => stripe }.merge(details.stringify_keys))
  end

  # Earned last month, with Stripe's own fees for it taken as that month ended:
  # the same $136.00 is expected again this month.
  def earned(cents)
    CocoScoutLedgerEntry.create!(entry_type: "ticket_fee", amount_cents: cents + 13_600, occurred_at: last_month + 14.days, organization: organization)
    CocoScoutLedgerEntry.create!(entry_type: "stripe_fee", amount_cents: -13_600, occurred_at: last_month.end_of_month.in_time_zone.change(hour: 12),
                                 description: "Connect (#{last_month.iso8601} - #{last_month.end_of_month.iso8601}): Active Account Billing")
  end

  def own
    money = CocoScoutMoneyNow.new(check: PlatformReconciliation.latest)
    described_class.new(money: money, must: StripeWithdrawalPlan.new(money: money).must)
  end

  it "says what is ours and what is the organizations', and what ours is made of" do
    check_row(stripe: 525_000, held: 500_000, ours: 25_000)
    earned(25_000)

    expect(own).to have_attributes(ours_cents: 25_000, organizations_cents: 500_000, in_stripe_cents: 525_000, ours_percent: 5, short?: false, differs?: false)
    expect(own.parts.map { |part| [ part.key, part.cents ] }).to eq([ [ :free, 11_400 ], [ :fees, 13_600 ] ])
    expect(own.parts.sum(&:cents)).to eq(own.ours_cents)
    expect(own.over_cents).to eq(0)
    expect(own.part_percents).to eq(free: 45.6, fees: 54.4)
  end

  it "puts what no named part explains on one line, so the parts still add up to ours" do
    # A $30.00 bank debit Stripe shows that isn't anyone's yet: Can move leaves it.
    check_row(stripe: 525_000, held: 500_000, ours: 25_000, in_transit_cents: 3_000)
    earned(25_000)

    expect(own.parts.map { |part| [ part.key, part.cents ] }).to eq([ [ :free, 8_400 ], [ :fees, 13_600 ], [ :held, 3_000 ] ])
    expect(own.parts.sum(&:cents)).to eq(25_000)
  end

  it "says when Stripe's own balance and our records disagree" do
    # $40.00 more in Stripe than our records add up to: it isn't ours, so ours is the same.
    check_row(stripe: 529_000, held: 500_000, ours: 25_000, difference: 4_000)
    earned(25_000)

    expect(own).to have_attributes(differs?: true, ours_cents: 25_000, in_stripe_cents: 525_000)
    expect(own.parts.sum(&:cents)).to eq(25_000)
  end

  it "says by how much the parts are more than is ours, and that nothing is free" do
    check_row(stripe: 505_000, held: 500_000, ours: 5_000)
    earned(5_000)

    expect(own.parts.map { |part| [ part.key, part.cents ] }).to eq([ [ :free, 0 ], [ :fees, 13_600 ] ])
    expect(own.over_cents).to eq(8_600)
    expect(own.part_percents).to be_nil
  end

  it "has nothing of ours while Stripe holds less than the organizations' balances" do
    check_row(stripe: 100_000, held: 130_985, ours: -30_985)
    CocoScoutLedgerEntry.create!(entry_type: "funding_cost", amount_cents: -50_000, occurred_at: Time.current)

    expect(own).to have_attributes(short?: true, short_cents: 50_000, ours_percent: 0, in_stripe_cents: 130_985, parts: [], over_cents: 0)
    expect(own.total_cents).to eq(-50_000)
  end

  it "adds up everything that is CocoScout's: in Stripe, in the bank, and owed to it" do
    check_row(stripe: 525_000, held: 500_000, ours: 25_000)
    earned(25_000)
    BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_open", kind: "usage", status: "open", amount_due_cents: 22_000,
                           amount_remaining_cents: 22_000, finalized_at: 2.days.ago, created_at: 2.days.ago, period_start: 30.days.ago)

    expect(own).to have_attributes(bank_known?: false, bank_cents: nil, owed_cents: 22_000, total_cents: 47_000)

    CompanyBank.save!(balance_cents: 193_000, least_cents: 0, through_on: nil)
    expect(own).to have_attributes(bank_known?: true, bank_cents: 193_000, total_cents: 240_000)
  end
end
