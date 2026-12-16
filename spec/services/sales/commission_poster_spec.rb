# frozen_string_literal: true

require "rails_helper"

# A sales rep's commission: 20% of CocoScout's fee in an organization's first
# year of selling, 10% after, taken back with the sale it came from (Tim,
# 2026-12-16).
RSpec.describe Sales::CommissionPoster do
  include ActiveJob::TestHelper

  let(:organization) { create(:organization, :pro) }
  let(:rep) { create(:sales_rep) }
  let(:production) { create(:production, organization: organization) }
  let(:listing) { create(:ticket_listing, show: create(:show, production: production)) }

  before { travel_to Time.zone.local(2027, 1, 20, 12) }
  after { travel_back }

  def sell(fee: 100, at: Time.current, **attributes)
    order = create(:ticket_order, ticket_listing: listing, status: "paid", paid_at: at, platform_fee_cents: fee, total_cents: 5_000, **attributes)
    OrgCashEntry.post!(organization: organization, entry_type: "ticket_sale", amount_cents: 4_700, source: order, occurred_at: at)
    order
  end

  def refund(order, waived:, at: Time.current)
    back = TicketRefund.create!(ticket_order: order, organization: organization, amount_cents: 2_500, platform_fee_waived_cents: waived, org_debit_cents: 2_400,
                                status: "succeeded", created_at: at)
    OrgCashEntry.post!(organization: organization, entry_type: "ticket_refund", amount_cents: -2_400, source: back, occurred_at: at)
    back
  end

  def give_rep = SalesAssignment.give!(organization, rep, starts_on: Date.new(2027, 1, 1))
  def earned = CommissionEntry.sum(:commission_cents)

  it "earns 10 cents a ticket in year one, and nothing for an organization with no rep" do
    sell
    expect(CommissionEntry.count).to eq(0)

    give_rep
    sell(fee: 150)
    expect(earned).to eq(30)
    expect(CommissionEntry.last).to have_attributes(percent: 20, fee_cents: 150, units: 3, month: Date.new(2027, 1, 1), kind: "sale")
  end

  it "earns nothing on a sale with no fee, or one that didn't come through CocoScout" do
    give_rep
    sell(fee: 0)
    sell(money_path: "outside") if TicketOrder::MONEY_PATHS.include?("outside")
    expect(earned).to eq(0)
  end

  it "goes to 10% twelve months after the first paid sale, whoever the rep is by then" do
    give_rep
    sell
    travel_to Time.zone.local(2028, 1, 19, 12)
    sell
    expect(earned).to eq(40)

    other = create(:sales_rep, name: "Sam Okafor")
    SalesAssignment.give!(organization, other, starts_on: Date.new(2028, 1, 20))
    travel_to Time.zone.local(2028, 1, 20, 12)
    sell
    expect(other.commission_entries.sole).to have_attributes(percent: 10, commission_cents: 10)
    expect(rep.commission_entries.sum(:commission_cents)).to eq(40)
  end

  it "takes a refund back at the rate the sale earned, in the month the refund lands" do
    give_rep
    order = sell
    travel_to Time.zone.local(2028, 3, 2, 12)
    refund(order, waived: 50)

    taken = CommissionEntry.find_by!(kind: "refund")
    expect(taken).to have_attributes(fee_cents: -50, percent: 20, commission_cents: -10, month: Date.new(2028, 3, 1), units: -1)
  end

  it "keeps the commission when the organization kept the fees on a refund" do
    give_rep
    refund(sell, waived: 0)
    expect(earned).to eq(20)
  end

  it "never changes a closed month: what changes later lands in the open one" do
    give_rep
    order = sell
    travel_to Time.zone.local(2027, 2, 5, 12)
    CommissionMonth.close_due!(rep)
    expect(CommissionMonth.sole).to have_attributes(month: Date.new(2027, 1, 1), earned_cents: 20)

    # The sale's fee is corrected, and a refund dated in January arrives.
    order.update!(platform_fee_cents: 150)
    refund(order, waived: 50, at: Time.zone.local(2027, 1, 30, 12))
    expect(CommissionEntry.for_month(Date.new(2027, 1, 1)).sum(:commission_cents)).to eq(20)
    expect(CommissionEntry.for_month(Date.new(2027, 2, 1)).order(:kind).pluck(:kind, :commission_cents)).to eq([ [ "refund", -10 ], [ "sale", 10 ] ])

    described_class.rebuild!(organization)
    expect(earned).to eq(20)
  end

  it "takes a disputed sale's commission out when the bank takes the money, and restores it when it's won" do
    give_rep
    order = sell
    dispute = ChargeDispute.create!(organization: organization, source: order, stripe_dispute_id: "dp_1", status: "needs_response", amount_cents: 5_000)
    expect(earned).to eq(0)

    travel_to Time.zone.local(2027, 2, 6, 12)
    CommissionMonth.close_due!(rep)
    dispute.update!(status: "won")
    expect(earned).to eq(20)
    expect(CommissionEntry.find_by!(month: Date.new(2027, 2, 1))).to have_attributes(kind: "dispute", commission_cents: 20)
  end

  it "counts email credits paid by card or on a paid bill, and never Pro or the fees for people paid" do
    give_rep
    FollowerEmailBlock.create!(organization: organization, paid_by: "card", stripe_payment_intent_id: "pi_1", emails: 1_000, price_cents: 1_000)
    expect(earned).to eq(200)

    bill = BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_1", kind: "usage", status: "open", amount_paid_cents: 0,
                                  lines: [ { "description" => "Pro plan, January 2027", "amount_cents" => 2_900 },
                                           { "description" => "5 performers", "amount_cents" => 1_500 },
                                           { "description" => "1,000 email credits for Newsletters, purchased in January 2027", "amount_cents" => 500 } ])
    expect(earned).to eq(200)
    bill.update!(status: "paid", paid_at: Time.current, amount_paid_cents: 4_900)
    expect(earned).to eq(300)
  end

  it "stops after a rep's last day and after the commission is ended" do
    give_rep
    sell
    rep.leave!(Date.new(2027, 1, 20))
    travel_to Time.zone.local(2027, 1, 21, 12)
    sell
    expect(earned).to eq(20)
    expect(SalesAssignment.on(organization, Date.current)).to be_nil
  end

  it "is worked out again when a rep is set from an earlier day" do
    sell
    perform_enqueued_jobs { give_rep }
    expect(earned).to eq(20)
  end

  it "agrees with CocoScout's ledger, and says so when it doesn't" do
    give_rep
    order = sell
    expect(Sales::CommissionCheck.difference(organization)).to be_nil
    CommissionEntry.where(source_id: order.id).update_all(fee_cents: 50)
    expect(Sales::CommissionCheck.difference(organization)).to have_attributes(counted_cents: 50, ledger_cents: 100)
  end

  it "carries a month below zero into the next, and closes on the 5th" do
    give_rep
    order = sell
    travel_to Time.zone.local(2027, 2, 5, 12)
    CommissionMonth.close_due!(rep)
    refund(order, waived: 100)
    travel_to Time.zone.local(2027, 3, 4, 12)
    CommissionMonth.close_due!(rep)
    expect(CommissionMonth.count).to eq(1)

    sell(fee: 500)
    travel_to Time.zone.local(2027, 4, 5, 12)
    CommissionMonth.close_due!(rep)
    february, march = CommissionMonth.order(:month).last(2)
    expect(february).to have_attributes(total_cents: -20, owed_cents: 0, ready?: false)
    expect(march).to have_attributes(earned_cents: 100, carried_in_cents: -20, owed_cents: 80, ready?: true)
  end

  it "is a cost in Finances in the month it was earned" do
    give_rep
    sell(fee: 500)
    finances = CocoScoutFinances.new("2027-01")
    expect(finances.commission_cents).to eq(100)
    expect(finances.fixed_costs.last).to include(name: "Sales commission", lines: [ [ "Andie Wonnacott", 100 ] ])
    # A cost beside the ledger, never a line in it.
    expect(CocoScoutLedgerEntry.where(source_type: "CommissionEntry")).to be_empty
  end
end
