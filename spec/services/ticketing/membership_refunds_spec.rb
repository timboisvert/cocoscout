# frozen_string_literal: true

require "rails_helper"

# Refund on a membership, all or part (the 1.7 plan's "Fix on main first"
# item 5; Tim, 2026-12-13). A part refund keeps the membership; the rest
# ends it and gives back our 50¢. Every piece of money lands where an order
# refund's does: the organization's balance, CocoScout's ledger, the card
# processor's refund line, and Books.
RSpec.describe Ticketing::MembershipRefunds do
  let(:manager) { create(:user) }
  let(:org) { create(:organization, :pro) }
  let(:level) { org.ticket_membership_levels.create!(name: "Friend", price_cents: 6_000, status: "on_sale") }

  before do
    TicketingProfile.for(org).update!(enabled: true, default_fee_mode: "buyer")
    allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_part"), double(id: "re_rest"))
  end

  def paid_membership(at: 3.days.ago)
    purchase = Ticketing::Memberships.start!(level: level, email: "bella@example.com", name: "Bella Swan")
    purchase.update!(stripe_payment_intent_id: "pi_member")
    membership = purchase.ticket_memberships.first
    Ticketing::Memberships.settle!(membership, paid_at: at)
    membership.reload
  end

  def balance(key) = ChartOfAccounts.account(org, key).natural_balance_cents
  def platform(record) = CocoScoutLedgerEntry.where(source: record, entry_type: "ticket_refund").sum(:amount_cents)

  def matched(refund)
    row = StripeBalanceTransaction.new(reporting_category: "refund", source_id: refund.stripe_refund_id, refs: {}, amount_cents: -refund.amount_cents)
    StripeTransactionMatcher.apply!(row)
  end

  it "refunds part and keeps the membership, then the rest, which ends it and gives back our 50 cents" do
    membership = paid_membership
    total = membership.total_cents
    expect([ membership.price_cents, membership.platform_fee_cents, membership.buyer_fee_cents ]).to eq([ 6_000, 50, total - 6_000 ])
    expect(balance(:membership_dues)).to eq(6_000)

    part = described_class.refund!(membership, amount_cents: 2_000, by: manager)
    expect(Stripe::Refund).to have_received(:create)
      .with(hash_including(payment_intent: "pi_member", amount: 2_000), { idempotency_key: "membership-refund-#{part.id}" })
    expect([ part.status, part.stripe_refund_id, part.org_debit_cents, part.platform_fee_waived_cents ]).to eq([ "succeeded", "re_part", 2_000, 0 ])
    expect(OrgCashEntry.find_by(source: part, entry_type: "membership_refund").amount_cents).to eq(-2_000)
    expect(platform(part)).to eq(0)
    expect(membership.reload.status).to eq("active")
    expect([ membership.refunded_cents, membership.refundable_cents ]).to eq([ 2_000, total - 2_000 ])

    rest = described_class.refund!(membership, amount_cents: total - 2_000, by: manager)
    expect([ rest.org_debit_cents, rest.platform_fee_waived_cents ]).to eq([ total - 2_000 - 50, 50 ])
    expect(OrgCashEntry.find_by(source: rest, entry_type: "membership_refund").amount_cents).to eq(-(total - 2_050))
    expect(platform(rest)).to eq(-50)
    expect(membership.reload.status).to eq("canceled")
    expect(membership.refundable_cents).to eq(0)

    # The dues and the fees the buyer paid come all the way back off the
    # books; the organization keeps the processing as a cost; the books balance.
    expect([ balance(:membership_dues), balance(:fees_paid_by_buyers) ]).to eq([ 0, 0 ])
    expect(balance(:cocoscout_balance)).to eq(OrgCashEntry.where(organization: org).sum(:amount_cents))
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)

    # The card processor's refund lines are matched to them.
    expect(matched(part)).to have_attributes(category: "ticket_refund", matched: part, match_status: "matched")
    expect(matched(rest)).to have_attributes(category: "ticket_refund", matched: rest, match_status: "matched")
  end

  it "refuses more than is left, and a membership with nothing left" do
    membership = paid_membership
    expect { described_class.refund!(membership, amount_cents: membership.total_cents + 1) }
      .to raise_error(described_class::Error, "You can refund at most #{ActiveSupport::NumberHelper.number_to_currency(membership.total_cents / 100.0)}.")
    expect { described_class.refund!(membership, amount_cents: 0) }.to raise_error(described_class::Error, "Enter an amount to refund.")

    described_class.refund!(membership, amount_cents: membership.total_cents)
    expect { described_class.refund!(membership.reload, amount_cents: 100) }.to raise_error(described_class::Error, "This membership has been refunded in full.")
    expect(membership.refunds.count).to eq(1)
  end

  it "is refunded the day it was paid from its own money, though that money is still waiting its two days" do
    membership = paid_membership(at: 1.hour.ago)
    expect(CocoScoutBalance.available_cents(org)).to eq(0)

    described_class.refund!(membership, amount_cents: membership.total_cents)
    expect(membership.reload.status).to eq("canceled")
  end

  it "takes nothing from the balance when the card processor refuses" do
    membership = paid_membership
    allow(Stripe::Refund).to receive(:create).and_raise(Stripe::InvalidRequestError.new("Charge already refunded", nil))

    expect { described_class.refund!(membership, amount_cents: 1_000) }
      .to raise_error(described_class::Error, "The card processor couldn't refund it: Charge already refunded")
    refund = membership.refunds.sole
    expect([ refund.status, refund.error ]).to eq([ "failed", "Charge already refunded" ])
    expect(OrgCashEntry.where(source: refund)).to be_empty
    expect([ membership.reload.status, membership.refundable_cents ]).to eq([ "active", membership.total_cents ])
  end
end
