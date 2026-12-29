# frozen_string_literal: true

require "rails_helper"

# An upgrade the buyer pays for by card (Tim, 2026-12-28): an invoice for
# the difference goes to them, and their tickets change when it is paid.
RSpec.describe TicketUpgrades do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro) }
  let(:friday) { create(:ticket_listing, organization: org) }
  let!(:general) { friday.ticket_tiers.create!(name: "General", price_cents: 2_000) }
  let!(:vip) { friday.ticket_tiers.create!(name: "VIP", price_cents: 3_500, quantity: 1) }
  let(:manager) { create(:user) }

  before do
    friday.show.update!(date_and_time: 5.days.from_now.change(hour: 19, min: 30))
    allow(Stripe::Refund).to receive(:create).and_return(double("refund", id: "re_1"))
  end

  def sold(count, tier: general, intent: "pi_sale", email: "avery@example.com")
    order = TicketCheckout.start!(listing: friday, quantities: { tier.id.to_s => count.to_s })
    order.update!(buyer_name: "Avery Buyer", buyer_email: email)
    TicketOrderSettlement.settle!(order, payment_intent_id: intent)
    order.reload
  end

  def request!(order)
    described_class.request!(order, target: friday, ticket_ids: order.tickets.pluck(:id), chosen_tiers: { general.id => vip.id }, by: manager)
  end

  it "invoices the buyer for the difference, and changes the tickets when it is paid" do
    order = sold(1)
    old = order.tickets.sole
    upgrade = request!(order)
    invoice = upgrade.invoice

    expect(upgrade.attributes.slice("status", "amount_cents")).to eq("status" => "waiting", "amount_cents" => 1_500)
    expect(invoice.attributes.slice("status", "total_cents", "bill_to_email", "category_key", "pay_by_card", "pay_by_bank", "pay_by_check", "sent_count"))
      .to eq("status" => "open", "total_cents" => 1_500, "bill_to_email" => "avery@example.com", "category_key" => "tickets",
             "pay_by_card" => true, "pay_by_bank" => false, "pay_by_check" => false, "sent_count" => 1)
    expect(invoice.invoice_lines.sole.description).to include("Upgrade to VIP: 1 ticket")
    # Nothing has changed yet, and a second request is refused.
    expect([ order.reload.status, old.reload.status ]).to eq(%w[paid valid])
    expect { request!(order) }.to raise_error(described_class::Error, /already waiting to be paid/)

    invoice.receive!(on: Date.current, amount_cents: 1_500, via: "online", reference: "cs_1")

    upgrade.reload
    now = upgrade.ticket_exchange.to_order.tickets.sole
    expect([ upgrade.status, upgrade.ticket_exchange.settled, upgrade.ticket_exchange.collected_cents ]).to eq([ "done", "invoice", 0 ])
    expect(now.attributes.slice("ticket_tier_id", "price_cents", "discount_cents", "status")).to eq("ticket_tier_id" => vip.id, "price_cents" => 3_500, "discount_cents" => 1_500, "status" => "valid")
    expect(TicketDoor.new(friday, manager).check_in(old.code).ticket).to eq(now)
    # The show's ticket sales count what was paid on the invoice too.
    expect(friday.show.show_financials.ticket_sales_lines.sole.amount).to eq(35)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
  end

  it "is stuck when the seats went while the invoice was out, and can be tried again" do
    order = sold(1)
    upgrade = request!(order)
    other = sold(1, tier: vip, intent: "pi_other", email: "sam@example.com")
    upgrade.invoice.receive!(on: Date.current, amount_cents: 1_500, via: "online", reference: "cs_1")

    expect(upgrade.reload.status).to eq("stuck")
    expect(upgrade.problem).to be_present
    expect(order.reload.status).to eq("paid")
    expect { described_class.retry!(upgrade) }.to raise_error(described_class::Error)

    vip.update!(quantity: 2)
    described_class.retry!(upgrade.reload)
    expect([ upgrade.reload.status, upgrade.ticket_exchange.to_order.tickets.sole.ticket_tier ]).to eq([ "done", vip ])
  end

  it "can be canceled while it waits, which voids the invoice; voiding the invoice cancels it too" do
    upgrade = request!(sold(1))
    described_class.cancel!(upgrade)
    expect([ upgrade.reload.status, upgrade.invoice.status ]).to eq(%w[canceled void])

    again = request!(sold(1, intent: "pi_two"))
    again.invoice.void!("Not needed")
    expect(again.reload.status).to eq("canceled")
  end

  it "needs somewhere to send the link" do
    order = sold(1)
    order.update_columns(buyer_email: nil)
    expect { request!(order) }.to raise_error(described_class::Error, /Add the buyer's email/)
  end
end
