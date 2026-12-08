# frozen_string_literal: true

require "rails_helper"

# November 2026's first bills left out everyone October's bill had counted,
# though Stripe charged CocoScout for them in November too. The month is
# billed again: the old bill given back in full, one corrected bill in its
# place (Tim, 2026-12-06: "refund the one that just happened ... draft a new
# one, correct it, send it, and charge it").
RSpec.describe UsageRebill do
  include ActiveJob::TestHelper

  let(:org) do
    create(:organization, stripe_customer_id: "cus_sg", staffing_subscription_id: "sub_usage", funding_payment_method_type: "us_bank_account",
                          pro_monthly_from: Time.zone.local(2026, 11, 1))
  end
  let(:november) { Date.new(2026, 11, 1) }

  def pay(person, staff: false)
    batch = org.payout_batches.create!(kind: "payout", status: "completed", trigger: "manual", total_cents: 10_000)
    item = batch.items.create!(payee: person, amount_cents: 10_000, status: "pending")
    PayoutContribution.create!(payout_batch: batch, payout_batch_item: item, payee: person, amount_cents: 10_000,
                               label: staff ? "Shifts" : "Show pay", category: staff ? "staffing" : "performer")
    item.update_columns(status: "paid", paid_at: Time.zone.local(2026, 11, 6), stripe_transfer_id: "tr_#{item.id}")
  end

  # Two staff and three others paid in November. The first bill counted one
  # of each: Pro $29, $5, and $3 = $37, paid with $10 of credit and $27.
  let!(:old_bill) do
    staff = create_list(:person, 2)
    others = create_list(:person, 3)
    staff.each { |person| pay(person, staff: true) }
    others.each { |person| pay(person) }
    StaffActivation.record!(organization: org, person: staff.first, month: november)
    PerformerActivation.record!(organization: org, person: others.first, month: november)
    BillingInvoice.create!(organization: org, stripe_invoice_id: "in_old", number: "SG-0006", kind: "usage", status: "paid",
                           amount_due_cents: 2_700, amount_paid_cents: 2_700, balance_applied_cents: 1_000, paid_at: Time.zone.local(2026, 12, 1),
                           period_start: Time.zone.local(2026, 10, 31), period_end: Time.zone.local(2026, 11, 30),
                           lines: [ { "description" => "Pro plan, November 2026", "amount_cents" => 2_900 }, { "description" => "usage", "amount_cents" => 800 } ])
  end

  def stripe_invoice(status, lines: [], amount_due: 0, amount_paid: 0, balance: nil)
    Stripe::Invoice.construct_from(
      id: "in_new", customer: "cus_sg", number: "SG-0007", status: status, amount_due: amount_due, amount_paid: amount_paid,
      amount_remaining: amount_due - amount_paid, period_start: Time.zone.local(2026, 12, 6).to_i, period_end: Time.zone.local(2026, 12, 6).to_i,
      starting_balance: balance ? -balance : 0, ending_balance: balance ? 0 : nil,
      metadata: { kind: "usage_rebill", month: "2026-11-01", organization_id: org.id, replaces: "in_old" },
      status_transitions: { finalized_at: status == "draft" ? nil : Time.zone.local(2026, 12, 6).to_i, paid_at: status == "paid" ? Time.zone.local(2026, 12, 6).to_i : nil },
      lines: { data: lines.map { |description, cents| { description: description, quantity: 1, amount: cents } } }
    )
  end

  before do
    allow(Stripe::Customer).to receive(:retrieve).with("cus_sg")
      .and_return(Stripe::Customer.construct_from(id: "cus_sg", invoice_settings: { default_payment_method: "pm_bank" }))
  end

  it "says what billing the month again would do, without touching anything" do
    plan = described_class.plan(org, november)
    expect(plan).to have_attributes(old_bill: old_bill, refund_cents: 2_700, credit_cents: 1_000, staff: 2, others: 3,
                                    total_cents: 2_900 + 1_000 + 900, old_total_cents: 3_700, more_cents: 1_100, charge_cents: 3_800)
    expect(old_bill.reload.credit_notes_cents).to eq(0)
  end

  let(:new_lines) { [ [ "Pro plan, November 2026", 2_900 ], [ "Correction: 2 staff and 3 others paid through CocoScout in November 2026", 1_900 ] ] }

  it "drafts and checks the corrected bill, then gives the old bill back in full, and finalizes and charges the new one" do
    expect(Stripe::Invoice).to receive(:create)
      .with(hash_including(customer: "cus_sg", collection_method: "charge_automatically", default_payment_method: "pm_bank", pending_invoice_items_behavior: "exclude",
                           description: "November 2026, corrected. This bill replaces bill SG-0006, which was refunded in full.",
                           metadata: hash_including(kind: "usage_rebill", month: "2026-11-01", replaces: "in_old")),
            { idempotency_key: "usage-rebill-bill-in_old" })
      .and_return(stripe_invoice("draft"))
    items = []
    allow(Stripe::InvoiceItem).to receive(:create) { |params, _| items << [ params[:description], params[:amount], params[:invoice] ] }
    # The draft before its lines, then with them.
    expect(Stripe::Invoice).to receive(:retrieve).with("in_new").and_return(stripe_invoice("draft"), stripe_invoice("draft", lines: new_lines, amount_due: 4_800))
    # Nothing is refunded until the draft carries the whole month.
    expect(Stripe::CreditNote).to receive(:create)
      .with(hash_including(invoice: "in_old", refund_amount: 2_700, credit_amount: 1_000,
                           lines: [ hash_including(type: "custom_line_item", unit_amount: 3_700) ],
                           memo: a_string_including("November 2026 is billed again in full", "a corrected bill replaces it")),
            { idempotency_key: "usage-rebill-give-back-in_old" }) do
      expect(items.size).to eq(2)
      Stripe::CreditNote.construct_from(id: "cn_1")
    end
    expect(Stripe::Invoice).to receive(:finalize_invoice).with("in_new", { auto_advance: true })
                                                         .and_return(stripe_invoice("open", lines: new_lines, amount_due: 3_800, balance: 1_000))
    expect(Stripe::Invoice).to receive(:pay).with("in_new")
    expect(Stripe::Invoice).to receive(:retrieve).with({ id: "in_new", expand: [ "payments" ] })
                                                 .and_return(stripe_invoice("paid", lines: new_lines, amount_due: 3_800, amount_paid: 3_800, balance: 1_000))

    result = nil
    expect { result = described_class.run!(org, november) }
      .to have_enqueued_job(BillingRefundEmailJob).with(old_bill.id, 2_700, 1_000, a_string_including("left out people you paid in November 2026", "comes in its own email"))

    # Everyone paid in November is recorded, and the new bill charges them.
    expect([ StaffActivation, PerformerActivation ].map { |model| model.where(organization: org).for_month(november).count }).to eq([ 2, 3 ])
    expect(items).to contain_exactly([ "Pro plan, November 2026", 2_900, "in_new" ],
                                     [ "Correction: 2 staff and 3 others paid through CocoScout in November 2026", 1_900, "in_new" ])
    expect(result).to include(refunded_cents: 2_700, credit_returned_cents: 1_000, old_bill: "SG-0006", new_bill: "SG-0007",
                              new_bill_cents: 4_800, charged_cents: 3_800, status: "Paid")

    # The old bill is given back in full; the new one is November's bill,
    # not a second bill for the month, and nothing on it is owed back.
    new_bill = BillingInvoice.find_by!(stripe_invoice_id: "in_new")
    expect(old_bill.reload).to have_attributes(credit_notes_cents: 3_700, given_back_in_full?: true)
    expect(new_bill).to have_attributes(kind: "usage", status: "paid", covered_month: november, title: "November 2026: Pro and usage",
                                        balance_applied_cents: 1_000, replaces: old_bill)
    expect(BillingInvoice.duplicate_ids).to be_empty
    expect(UsageMonth.new(org, november).bill).to eq(new_bill)
    expect(UsageOverbilling.all_rows).to be_empty
    expect(CocoScoutInvoice.document(new_bill).notes).to eq([ "This bill replaces bill SG-0006, which was refunded in full." ])
    expect(BillingInvoiceEmailContent.for(new_bill, "Tim")["how_paid"]).to start_with("This bill replaces bill SG-0006, which was refunded in full. It's paid automatically")

    # November earns the whole new bill: its money, and the credit it used.
    StripeBalanceTransaction.create!(stripe_id: "txn_back", txn_type: "refund", reporting_category: "refund", amount_cents: -2_700, net_cents: -2_700,
                                     occurred_at: Time.current, category: "billing_refund", match_status: "matched", matched: old_bill)
    CocoScoutLedgerPoster.post_for!(StripeBalanceTransaction.find_by!(stripe_id: "txn_back"))
    finances = CocoScoutFinances.new("2026-11")
    expect(finances.income_cents).to eq(4_800)
    pro = finances.streams.find { |stream| stream[:key] == :pro }
    expect(pro[:net_cents]).to eq(2_900)

    # And it can't be billed a third time.
    expect { described_class.run!(org, november) }.to raise_error(described_class::NotPossible, /already billed again: bill SG-0007/)
  end

  it "refuses before any money moves when there is nothing to charge the new bill to" do
    allow(Stripe::Customer).to receive(:retrieve).with("cus_sg").and_return(Stripe::Customer.construct_from(id: "cus_sg", invoice_settings: { default_payment_method: nil }))
    allow(Stripe::Subscription).to receive(:retrieve).with("sub_usage").and_return(Stripe::Subscription.construct_from(id: "sub_usage", default_payment_method: nil))
    expect(Stripe::CreditNote).not_to receive(:create)
    expect(Stripe::Invoice).not_to receive(:create)
    expect { described_class.run!(org, november) }.to raise_error(described_class::NotPossible, /no payment method on file/)

    # The monthly bill's own payment method will do.
    allow(Stripe::Subscription).to receive(:retrieve).with("sub_usage").and_return(Stripe::Subscription.construct_from(id: "sub_usage", default_payment_method: "pm_sub"))
    expect(described_class.send(:payment_method_for, org)).to eq("pm_sub")
  end

  it "refunds and charges nothing when the draft doesn't come to what the month comes to" do
    allow(Stripe::Invoice).to receive(:create).and_return(stripe_invoice("draft"))
    allow(Stripe::InvoiceItem).to receive(:create)
    allow(Stripe::Invoice).to receive(:retrieve).with("in_new").and_return(stripe_invoice("draft"), stripe_invoice("draft", lines: [ [ "Pro plan, November 2026", 2_900 ] ], amount_due: 2_900))
    given_back = finalized = 0
    allow(Stripe::CreditNote).to receive(:create) { given_back += 1 and Stripe::CreditNote.construct_from(id: "cn_1") }
    allow(Stripe::Invoice).to receive(:finalize_invoice) { finalized += 1 and stripe_invoice("open", lines: new_lines, amount_due: 3_800, balance: 1_000) }
    expect { described_class.run!(org, november) }.to raise_error(described_class::NotPossible, /comes to \$29.00, not the \$48.00 the month comes to. Nothing was refunded or charged/)
    expect([ given_back, finalized, old_bill.reload.credit_notes_cents ]).to eq([ 0, 0, 0 ])

    # Run again once the draft is right: it picks the draft up, no second one.
    expect(Stripe::Invoice).not_to receive(:create)
    allow(Stripe::Invoice).to receive(:retrieve).with("in_new").and_return(stripe_invoice("draft", lines: new_lines, amount_due: 4_800))
    allow(Stripe::Invoice).to receive(:pay)
    allow(Stripe::Invoice).to receive(:retrieve).with({ id: "in_new", expand: [ "payments" ] })
                                                .and_return(stripe_invoice("open", lines: new_lines, amount_due: 3_800, balance: 1_000))
    expect(described_class.run!(org, november)).to include(new_bill: "SG-0007", charged_cents: 3_800)
    expect([ given_back, finalized, old_bill.reload.credit_notes_cents ]).to eq([ 1, 1, 3_700 ])
  end

  it "refuses a month whose bill already charged what the month comes to" do
    old_bill.update!(amount_due_cents: 3_800, amount_paid_cents: 3_800)
    expect(Stripe::CreditNote).not_to receive(:create)
    expect { described_class.run!(org, november) }.to raise_error(described_class::NotPossible, /Nothing to bill again/)
  end

  it "keeps a late draft event from taking a finalized bill back to a draft" do
    BillingInvoiceSync.sync!(stripe_invoice("open", lines: [ [ "Pro plan, November 2026", 2_900 ] ], amount_due: 2_900), organization: org)
    record = BillingInvoiceSync.sync!(stripe_invoice("draft"), organization: org)
    expect(record.reload).to have_attributes(status: "open", amount_due_cents: 2_900)
  end
end
