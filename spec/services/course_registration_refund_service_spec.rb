# frozen_string_literal: true

require "rails_helper"

RSpec.describe CourseRegistrationRefundService do
  let(:org) { create(:organization, :pro, owner: create(:user)) }
  let(:production) { create(:production, organization: org, production_type: "course") }
  let(:offering) { create(:course_offering, production: production, price_cents: 5000) }

  before { allow(Stripe).to receive(:api_key).and_return("sk_test_x") }

  it "refunds through Stripe, marks the registration refunded, and keeps the refund id" do
    registration = create(:course_registration, course_offering: offering, amount_cents: 5000, cocoscout_fee_cents: 500,
                                                status: "confirmed", stripe_payment_intent_id: "pi_1")
    allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_1"))

    result = described_class.call(registration)

    expect(result).to be_ok
    expect(Stripe::Refund).to have_received(:create).with(
      hash_including(payment_intent: "pi_1"),
      { idempotency_key: a_string_matching(/\Acourse-registration-refund-#{registration.id}-#{registration.refund_amount_cents(keep_fees: false)}-\d+\z/) }
    )
    expect(registration.reload).to have_attributes(status: "refunded", stripe_refund_id: "re_1")
    expect(registration.refunded_at).to be_present
  end

  it "posts the refund on the org's cash ledger" do
    registration = create(:course_registration, course_offering: offering, amount_cents: 5000, cocoscout_fee_cents: 500,
                                                status: "confirmed", stripe_payment_intent_id: "pi_1")
    allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_1"))

    described_class.call(registration)

    expect(OrgCashEntry.where(source: registration, entry_type: "refund").sum(:amount_cents)).to eq(-4500)
  end

  # A seat's money waits two days before it can be spent (CocoScoutBalance),
  # but it's there for its own refund, so one refunded the day it was paid is
  # treated as it would be two days later.
  it "refunds a seat the day it was paid from its own money, though that money is still waiting" do
    allow(OrgCashEntry).to receive(:enforcement_enabled?).and_return(true)
    TicketingProfile.for(org).update!(enabled: true)
    registration = create(:course_registration, course_offering: offering, amount_cents: 5000, cocoscout_fee_cents: 500,
                                                status: "confirmed", stripe_payment_intent_id: "pi_1")
    OrgCashEntry.post!(organization: org, entry_type: "course_registration", amount_cents: 4500, source: registration, occurred_at: 1.hour.ago)
    allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_1"))
    expect(CocoScoutBalance.available_cents(org)).to eq(0)

    result = described_class.call(registration)

    expect(result).to be_ok
    expect(OrgCashEntry.where(source: registration, entry_type: "refund").sum(:amount_cents)).to eq(-4500)
    expect(CocoScoutBalance.summary(org).settling_cents).to eq(0)
  end

  it "still refuses a seat whose money was already spent" do
    allow(OrgCashEntry).to receive(:enforcement_enabled?).and_return(true)
    TicketingProfile.for(org).update!(enabled: true)
    registration = create(:course_registration, course_offering: offering, amount_cents: 5000, cocoscout_fee_cents: 500,
                                                status: "confirmed", stripe_payment_intent_id: "pi_1")
    OrgCashEntry.post!(organization: org, entry_type: "course_registration", amount_cents: 4500, source: registration, occurred_at: 3.days.ago)
    OrgCashEntry.post!(organization: org, entry_type: "adjustment", amount_cents: -4000, description: "Paid out")
    allow(Stripe::Refund).to receive(:create)

    result = described_class.call(registration)

    expect(result).not_to be_ok
    expect(result.error).to eq("Your organization's held balance can't cover this refund right now.")
    expect(Stripe::Refund).not_to have_received(:create)
  end

  it "releases the ledger reservation and reports the error when Stripe refuses" do
    registration = create(:course_registration, course_offering: offering, amount_cents: 5000, cocoscout_fee_cents: 500,
                                                status: "confirmed", stripe_payment_intent_id: "pi_1")
    allow(Stripe::Refund).to receive(:create).and_raise(Stripe::StripeError.new("charge already refunded"))

    result = described_class.call(registration)

    expect(result).not_to be_ok
    expect(result.error).to include("charge already refunded")
    expect(registration.reload).to be_confirmed
    expect(OrgCashEntry.where(source: registration, entry_type: "refund")).to be_empty
  end

  it "just marks a registration that was never charged" do
    registration = create(:course_registration, course_offering: offering, amount_cents: 0, status: "confirmed",
                                                stripe_payment_intent_id: nil)
    allow(Stripe::Refund).to receive(:create)

    result = described_class.call(registration)

    expect(result).to be_ok
    expect(Stripe::Refund).not_to have_received(:create)
    expect(registration.reload).to be_refunded
  end

  it "refuses anything that isn't confirmed" do
    registration = create(:course_registration, course_offering: offering, status: "refunded")
    result = described_class.call(registration)
    expect(result).not_to be_ok
    expect(result.error).to include("Only confirmed")
  end
end
