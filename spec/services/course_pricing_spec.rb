# frozen_string_literal: true

require "rails_helper"

# A course registration is priced like a ticket order of one (Tim,
# 2026-12-09): 50 cents and card processing at cost, paid on top by the
# student or absorbed by the organization. $0 costs nothing. Our fee goes by
# the plan (Tim, 2026-12-21): $1.00 on Producer, 50 cents on Pro.
RSpec.describe CoursePricing do
  let(:org) { create(:organization, :pro) }
  let(:production) { create(:production, organization: org, production_type: "course") }
  let(:offering) { create(:course_offering, production: production, price_cents: 29_900) }
  let(:user) { create(:user) }
  let!(:person) { create(:person, user: user, email: user.email_address) }

  before { TicketTaxSetting.save!(org, kind: "courses", name: "Sales tax", percent: "10.25", mode: "added") }

  def ledger(registration)
    CocoScoutLedgerEntry.where(source: registration).pluck(:entry_type, :amount_cents).to_h
  end

  def paid!(registration, stripe_fee: 1_017)
    allow(registration).to receive(:record_stripe_fee!)
    CourseCheckoutSettlement.settle!(registration, payment_intent_id: "pi_#{registration.id}", charge_id: "ch_#{registration.id}")
    registration.update!(stripe_fee_cents: stripe_fee)
    registration.reload
  end

  it "starts every organization with the student paying the fees on top: a $299 course with 10.25% tax costs $340.32 and leaves the organization its $299" do
    expect(org.course_fee_mode).to eq("buyer")
    quote = described_class.quote(offering)
    expect([ quote.base_cents, quote.tax_cents, quote.platform_fee_cents, quote.processing_cents, quote.buyer_fee_cents, quote.total_cents ])
      .to eq([ 29_900, 3_065, 50, 1_017, 1_067, 34_032 ])
    expect(quote.org_net_cents).to eq(29_900 + 3_065)
    expect(quote.org_fee_cents).to eq(0)
    expect(described_class.preview(org, 29_900).total_cents).to eq(34_032)
  end

  it "charges $1.00 on the Producer plan and 50 cents on Pro, and nothing on a free course" do
    producer = create(:organization)
    run = create(:course_offering, production: create(:production, organization: producer, production_type: "course"), price_cents: 4_500)
    expect([ described_class.fee_cents(producer), described_class.fee_words(producer) ]).to eq([ 100, "$1" ])
    expect([ described_class.fee_cents(org), described_class.fee_words(org) ]).to eq([ 50, "50 cents" ])

    quote = described_class.quote(run)
    expect(quote.platform_fee_cents).to eq(100)
    # $45.00 and $1.00, grossed up for 2.9% + 30¢: the organization still gets its $45.00.
    expect([ quote.total_cents, quote.org_net_cents, quote.processing_cents ]).to eq([ 4_768, 4_500, 168 ])
    expect(described_class.preview(producer, 4_500).platform_fee_cents).to eq(100)

    run.update!(price_cents: 0)
    expect(described_class.quote(run)).to have_attributes(platform_fee_cents: 0, total_cents: 0)

    # A registration keeps the fee it was held at, whatever the plan is later.
    run.update!(price_cents: 4_500)
    registration = CourseCheckout.start!(offering: run, user: user)
    producer.update!(comped_indefinitely: true)
    expect(registration.reload.platform_fee_cents).to eq(100)
    expect(described_class.quote(run.reload).platform_fee_cents).to eq(50)
  end

  it "takes both fees out of the price when the organization absorbs them, or this run does" do
    org.update!(course_fee_mode: "org")
    quote = described_class.quote(offering)
    expect([ quote.total_cents, quote.buyer_fee_cents, quote.platform_fee_cents, quote.processing_cents ]).to eq([ 32_965, 0, 50, 986 ])
    expect(quote.org_fee_cents).to eq(1_036)
    expect(quote.org_net_cents).to eq(32_965 - 1_036)

    org.update!(course_fee_mode: "buyer")
    offering.update!(fee_mode: "org")
    expect(described_class.quote(offering).total_cents).to eq(32_965)
  end

  it "charges nothing on a course at $0" do
    offering.update!(price_cents: 0)
    quote = described_class.quote(offering)
    expect([ quote.total_cents, quote.platform_fee_cents, quote.processing_cents, quote.buyer_fee_cents, quote.fees? ]).to eq([ 0, 0, 0, 0, false ])
    registration = CourseCheckout.start!(offering: offering, user: user)
    expect([ registration.total_cents, registration.fee_mode, registration.cocoscout_fee_cents ]).to eq([ 0, nil, 0 ])
  end

  it "keeps the quote on the registration, credits the organization its price and tax, and posts our 50 cents and the processing on their own lines" do
    registration = paid!(CourseCheckout.start!(offering: offering, user: user))
    expect([ registration.total_cents, registration.fee_mode, registration.platform_fee_cents, registration.processing_cents, registration.buyer_fee_cents ])
      .to eq([ 34_032, "buyer", 50, 1_017, 1_067 ])
    expect(OrgCashEntry.find_by(source: registration, entry_type: "course_registration").amount_cents).to eq(32_965)
    expect(OrgPayout.owed_cents_for_course(offering)).to eq(32_965)
    expect(CoursePayoutCalculator.new(offering).revenue_summary).to include(total_revenue_cents: 29_900, platform_fee_cents: 0, net_revenue_cents: 29_900)
    expect(Courses::OfferingStats.new(offering).net_cents).to eq(29_900)
    expect(ledger(registration)).to eq("course_fee" => 50, "course_processing" => 1_017, "processing_cost" => -1_017)
  end

  it "takes the fees out of the organization's credit when it absorbs them" do
    org.update!(course_fee_mode: "org")
    registration = paid!(CourseCheckout.start!(offering: offering, user: user), stripe_fee: 986)
    expect([ registration.total_cents, registration.cocoscout_fee_cents ]).to eq([ 32_965, 1_036 ])
    expect(OrgCashEntry.find_by(source: registration, entry_type: "course_registration").amount_cents).to eq(32_965 - 1_036)
    expect(CoursePayoutCalculator.new(offering).revenue_summary).to include(platform_fee_cents: 1_036, net_revenue_cents: 29_900 - 1_036)
    expect(Courses::OfferingStats.new(offering).net_cents).to eq(29_900 - 1_036)
    expect(ledger(registration)).to eq("course_fee" => 50, "course_processing" => 986, "processing_cost" => -986)
  end

  describe "a refund, as a ticket is refunded" do
    let(:registration) { paid!(CourseCheckout.start!(offering: offering, user: user)) }

    it "gives back everything, never keeps our 50 cents, and leaves the card processing with the organization" do
      expect(Stripe::Refund).to receive(:create).with(hash_not_including(:amount), hash_including(:idempotency_key)).and_return(Stripe::Refund.construct_from(id: "re_all"))
      expect(CourseRegistrationRefundService.call(registration, notify: false)).to be_ok

      expect([ registration.reload.status, registration.refunded_cents ]).to eq([ "refunded", 34_032 ])
      expect(OrgCashEntry.find_by(source: registration, entry_type: "refund").amount_cents).to eq(-(34_032 - 50))
      # The organization ends short by the processing; we end with nothing but its cost covered.
      expect(OrgCashEntry.where(source: registration).sum(:amount_cents)).to eq(-1_017)
      expect(ledger(registration)).to include("course_fee" => 50, "course_processing" => 1_017, "course_refund" => -50)
    end

    it "keeps the fees the student paid on top when asked, refunding the course and its tax" do
      expect(Stripe::Refund).to receive(:create).with(hash_including(amount: 32_965), hash_including(:idempotency_key)).and_return(Stripe::Refund.construct_from(id: "re_kept"))
      expect(CourseRegistrationRefundService.call(registration, notify: false, keep_fees: true)).to be_ok

      expect(registration.reload.refunded_cents).to eq(32_965)
      expect(OrgCashEntry.find_by(source: registration, entry_type: "refund").amount_cents).to eq(-(32_965 - 50))
      expect(ledger(registration)).to include("course_refund" => -50)
    end
  end

  it "leaves a registration from before December 2026 at the 10% it was charged, and refunds it as it always was" do
    old = create(:course_registration, course_offering: offering, person: person, status: "confirmed", amount_cents: 20_000, tax_cents: 0,
                                       cocoscout_fee_cents: 2_000, stripe_fee_cents: 610, stripe_payment_intent_id: "pi_old", paid_at: 1.month.ago)
    expect([ old.ticket_fees?, old.total_cents, old.org_net_cents ]).to eq([ false, 20_000, 18_000 ])
    expect(OrgCashEntry.find_by(source: old, entry_type: "course_registration").amount_cents).to eq(18_000)
    expect(ledger(old)).to eq("course_fee" => 2_000, "processing_cost" => -610)

    allow(Stripe::Refund).to receive(:create).and_return(Stripe::Refund.construct_from(id: "re_old"))
    expect(CourseRegistrationRefundService.call(old, notify: false)).to be_ok
    expect(OrgCashEntry.find_by(source: old, entry_type: "refund").amount_cents).to eq(-18_000)
    expect(ledger(old.reload)).to include("course_refund" => -2_000)
  end
end
