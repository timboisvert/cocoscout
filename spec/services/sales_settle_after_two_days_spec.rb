# frozen_string_literal: true

require "rails_helper"

# Every sale's card money takes about two days to reach Stripe's available
# balance, so it isn't spendable before then (the 1.7 plan's "Fix on main
# first", item 3). Memberships and donations join no show, so they wait
# with course money; a pass waits while it runs, and two days from its sale
# when it ends sooner.
RSpec.describe "Sales settle after two days" do
  let(:org) { create(:organization, :pro) }

  before do
    TicketingProfile.for(org).update!(enabled: true)
    allow(Stripe::PaymentIntent).to receive(:retrieve)
      .and_return(Stripe::PaymentIntent.construct_from(id: "pi_card", latest_charge: { balance_transaction: { fee: 220 } }))
  end

  def membership_paid(at)
    level = org.ticket_membership_levels.create!(name: "Friend #{SecureRandom.hex(2)}", price_cents: 6_000, status: "on_sale")
    membership = Ticketing::Memberships.start!(level: level, email: "bella@example.com", name: "Bella Swan").ticket_memberships.first
    Ticketing::Memberships.settle!(membership, paid_at: at)
    membership.reload
  end

  it "holds a membership's money for two days, and counts it as ticket money" do
    fresh = membership_paid(1.hour.ago)
    summary = CocoScoutBalance.summary(org)
    expect(summary.settling_cents).to eq(fresh.org_net_cents)
    expect(summary.available_cents).to eq(0)
    expect(summary.sources[:tickets]).to eq(fresh.org_net_cents)

    old = membership_paid(3.days.ago)
    summary = CocoScoutBalance.summary(org)
    expect(summary.settling_cents).to eq(fresh.org_net_cents)
    expect(summary.available_cents).to eq(old.org_net_cents)
  end

  it "holds a donation's money for two days, and lists it as donations" do
    OrgCashEntry.post!(organization: org, entry_type: "donation", amount_cents: 1_900, source: org, description: "Donation", occurred_at: 1.hour.ago)
    summary = CocoScoutBalance.summary(org)
    expect([ summary.settling_cents, summary.available_cents, summary.sources[:donations] ]).to eq([ 1_900, 0, 1_900 ])

    OrgCashEntry.where(entry_type: "donation").update_all(occurred_at: 3.days.ago)
    summary = CocoScoutBalance.summary(org)
    expect([ summary.settling_cents, summary.available_cents ]).to eq([ 0, 1_900 ])
  end

  it "holds a pass that ended within two days of its sale until the two days pass" do
    production = create(:production, organization: org)
    pass = org.ticket_passes.create!(name: "Punch Card", kind: "punch_card", price_cents: 6_000, credits: 5, ends_on: 30.days.from_now.to_date,
                                     status: "on_sale", coverages_attributes: [ { production_id: production.id } ])
    purchase = TicketPassCredits.start!(pass: pass, quantity: 1)
    purchase.ticket_pass_holdings.update_all(holder_name: "Bella Swan", holder_email: "bella@example.com")
    TicketPurchaseSettlement.settle!(purchase.reload, payment_intent_id: "pi_card")
    holding = purchase.ticket_pass_holdings.first.reload
    expect(TicketBalance.summary(org).upcoming_cents).to eq(6_000)

    holding.update_columns(status: "ended", paid_at: 1.hour.ago)
    expect([ TicketBalance.summary(org).settling_cents, CocoScoutBalance.available_cents(org) ]).to eq([ 6_000, 0 ])

    holding.update_columns(paid_at: 3.days.ago)
    expect([ TicketBalance.summary(org).settling_cents, CocoScoutBalance.available_cents(org) ]).to eq([ 0, 6_000 ])
  end
end
