# frozen_string_literal: true

require "rails_helper"

# CocoScout's own money beside the theaters', both checked against Stripe:
# the balance lines Stripe reports are matched to the records that caused
# them, CocoScout's share of each payment lands in its own ledger, and the
# daily check finds Stripe's balance = held for theaters + CocoScout's own.
RSpec.describe "CocoScout's money" do
  let(:org) { create(:organization, :pro, stripe_account_id: "acct_theater", payouts_enabled: true) }
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: create(:production, organization: org), date_and_time: 2.weeks.from_now)) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }

  def line(id, type:, category:, amount:, fee: 0, source: nil)
    Stripe::BalanceTransaction.construct_from(
      id: id, object: "balance_transaction", type: type, reporting_category: category, amount: amount, fee: fee,
      net: amount - fee, currency: "usd", status: "available", created: Time.current.to_i, available_on: Time.current.to_i,
      description: nil, source: source
    )
  end

  def stripe_balance(cents)
    allow(Stripe::Balance).to receive(:retrieve).and_return(
      Stripe::Balance.construct_from(available: [ { amount: cents, currency: "usd" } ], pending: [ { amount: 0, currency: "usd" } ])
    )
  end

  def ours(type)
    CocoScoutLedgerEntry.where(entry_type: type).sum(:amount_cents)
  end

  def sell_two_tickets
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
    TicketOrderSettlement.settle!(order)
    order.reload.update!(stripe_payment_intent_id: "pi_tickets", stripe_fee_cents: 152)
    order
  end

  it "takes CocoScout's share of a ticket sale from what the theater wasn't credited" do
    order = sell_two_tickets
    credit = OrgCashEntry.find_by(source: order, entry_type: "ticket_sale").amount_cents

    expect(ours("ticket_fee")).to eq(100)
    expect(ours("ticket_processing")).to eq(order.total_cents - credit - 100)
    expect(ours("processing_cost")).to eq(-152)
  end

  # Production, 2026-12-21: a $39.00 registration with $4.00 tax and $2.11
  # of fees added for the student was charged $45.11, and the check said it
  # disagreed, expecting $43.00.
  it "expects a course registration's charge to carry the fees added for the student" do
    registration = create(:course_offering, production: create(:production, organization: org, production_type: "course"), price_cents: 3_900)
                   .course_registrations.create!(person: create(:person), status: :confirmed, amount_cents: 3_900, tax_cents: 400, buyer_fee_cents: 211,
                                                 fee_mode: "buyer", currency: "usd", registered_at: Time.current, paid_at: Time.current,
                                                 stripe_payment_intent_id: "pi_fees", stripe_fee_cents: 161)
    StripeBalanceTransaction.import!(line("txn_fees", type: "charge", category: "charge", amount: 4_511, fee: 161,
                                                      source: { id: "ch_fees", object: "charge", payment_intent: "pi_fees" }))
    row = StripeBalanceTransaction.find_by(stripe_id: "txn_fees")
    expect([ row.matched, row.expected_cents, row.match_status ]).to eq([ registration, 4_511, "matched" ])
  end

  it "accounts for every cent in Stripe, and lists what it can't" do
    order = sell_two_tickets
    registration = create(:course_offering, production: create(:production, organization: org, production_type: "course"), price_cents: 10_000)
                   .course_registrations.create!(person: create(:person), status: :confirmed, amount_cents: 10_000, tax_cents: 0, currency: "usd",
                                                 registered_at: Time.current, paid_at: Time.current, stripe_payment_intent_id: "pi_course",
                                                 cocoscout_fee_cents: 1_000, stripe_fee_cents: 320)
    batch = org.payout_batches.create!(kind: "payout", status: "funded", trigger: "manual", funding_status: "succeeded",
                                       funding_payment_intent_id: "pi_fund", total_cents: 200_000)
    OrgCashEntry.post!(organization: org, entry_type: "funding", amount_cents: 200_000, source: batch, description: "Funding")
    payee = create(:person, stripe_account_id: "acct_payee", payouts_enabled: true)
    item = batch.items.create!(payee: payee, amount_cents: 5_000, status: "pending")
    item.mark_paid!(transfer_id: "tr_payee")
    OrgCashEntry.post!(organization: org, entry_type: "transfer", amount_cents: -5_000, source: item, description: "Paid")
    withdrawal = org.balance_withdrawals.create!(amount_cents: 1_000, status: "sent", stripe_transfer_id: "tr_withdraw")
    OrgCashEntry.post!(organization: org, entry_type: "transfer", amount_cents: -1_000, source: withdrawal, description: "Withdrawal")
    org.update!(stripe_customer_id: "cus_org")
    BillingInvoice.create!(organization: org, stripe_invoice_id: "in_pro", kind: "pro", status: "paid", amount_due_cents: 2_000, amount_paid_cents: 2_000,
                           stripe_payment_intent_id: "pi_pro", paid_at: Time.current)

    lines = [
      line("txn_1", type: "charge", category: "charge", amount: order.total_cents, fee: 152, source: { id: "ch_1", object: "charge", payment_intent: "pi_tickets" }),
      line("txn_2", type: "charge", category: "charge", amount: 10_000, fee: 320, source: { id: "ch_2", object: "charge", payment_intent: "pi_course" }),
      line("txn_3", type: "payment", category: "charge", amount: 200_000, fee: 500, source: { id: "py_3", object: "charge", payment_intent: "pi_fund" }),
      line("txn_4", type: "transfer", category: "transfer", amount: -5_000, source: { id: "tr_payee", object: "transfer" }),
      line("txn_5", type: "transfer", category: "transfer", amount: -1_000, source: { id: "tr_withdraw", object: "transfer" }),
      line("txn_6", type: "charge", category: "charge", amount: 2_000, fee: 88, source: { id: "ch_6", object: "charge", customer: "cus_org", payment_intent: "pi_pro" }),
      line("txn_7", type: "stripe_fee", category: "fee", amount: -200, source: nil),
      line("txn_8", type: "payout", category: "payout", amount: -10_000, source: { id: "po_1", object: "payout" })
    ]
    lines.each { |l| StripeBalanceTransaction.import!(l) }
    stripe_balance(lines.sum(&:net))

    expect(StripeBalanceTransaction.pluck(:stripe_id, :category, :match_status).to_h { |id, c, s| [ id, [ c, s ] ] }).to eq(
      "txn_1" => %w[ticket_order matched], "txn_2" => %w[course_registration matched], "txn_3" => %w[run_funding matched],
      "txn_4" => %w[payee_transfer matched], "txn_5" => %w[withdrawal matched], "txn_6" => %w[billing matched],
      "txn_7" => %w[stripe_fee matched], "txn_8" => %w[payout_to_bank matched]
    )
    expect(StripeBalanceTransaction.find_by(stripe_id: "txn_2").organization).to eq(org)
    expect(ours("course_fee")).to eq(1_000)
    expect(ours("subscription")).to eq(2_000)
    expect(ours("funding_cost")).to eq(-500)
    expect(ours("payout_to_bank")).to eq(-10_000)

    row = PlatformReconciliationCheck.run!
    expect(row.details["import_complete"]).to be(true)
    expect(row.difference_cents).to eq(0)
    expect([ row.unmatched_count, row.mismatch_count ]).to eq([ 0, 0 ])
    expect(row).to be_clean
    expect(registration).to be_present

    # Something Stripe did that CocoScout knows nothing about.
    mystery = line("txn_9", type: "adjustment", category: "other_adjustment", amount: 500)
    StripeBalanceTransaction.import!(mystery)
    stripe_balance(lines.sum(&:net) + 500)
    row = PlatformReconciliationCheck.run!
    expect([ row.difference_cents, row.unmatched_count ]).to eq([ 500, 1 ])
    expect(row).not_to be_clean

    StripeBalanceTransaction.find_by(stripe_id: "txn_9").explain!(note: "Stripe goodwill credit", by: create(:user))
    row = PlatformReconciliationCheck.run!
    expect([ row.difference_cents, row.unmatched_count ]).to eq([ 0, 0 ])
    expect(ours("explained")).to eq(500)
  end

  it "flags a Stripe line whose amount disagrees with its record" do
    order = sell_two_tickets
    StripeBalanceTransaction.import!(line("txn_x", type: "charge", category: "charge", amount: order.total_cents + 1, fee: 152,
                                          source: { id: "ch_x", object: "charge", payment_intent: "pi_tickets" }))
    expect(StripeBalanceTransaction.find_by(stripe_id: "txn_x").match_status).to eq("mismatch")
  end

  it "counts a bank debit Stripe shows before it lands as on its way in, and drops one that bounced" do
    org.update!(stripe_customer_id: "cus_sg", funding_payment_method_id: "pm_bank", funding_payment_method_type: "us_bank_account")
    batch = org.payout_batches.create!(kind: "payout", status: "funding", trigger: "manual", funding_status: "processing",
                                       funding_payment_intent_id: "pi_run", total_cents: 205_873)
    funding = line("txn_run", type: "payment", category: "charge", amount: 205_873, fee: 500, source: { id: "py_run", object: "charge", payment_intent: "pi_run" })
    StripeBalanceTransaction.import!(funding)
    stripe_balance(funding.net)

    row = PlatformReconciliationCheck.run!
    expect([ row.difference_cents, row.details["in_transit_cents"] ]).to eq([ 0, 205_873 ])
    expect(row.details["in_transit"].sole).to include("label" => "Payout run ##{batch.id}: bank debit on its way")
    expect(row).to be_clean

    # It lands: the theater is credited and nothing is on its way any more.
    allow(PayoutBatchService).to receive(:process!)
    PayoutBatchService.advance_funding!(batch, "succeeded", funded_cents: 205_873)
    row = PlatformReconciliationCheck.run!
    expect([ row.difference_cents, row.details["in_transit_cents"] ]).to eq([ 0, 0 ])

    # Another run whose debit bounced: Stripe's failure line cancels its charge.
    bounced = org.payout_batches.create!(kind: "payout", status: "failed", trigger: "manual", funding_status: "failed",
                                         funding_payment_intent_id: "pi_bounce", total_cents: 10_000)
    StripeBalanceTransaction.import!(line("txn_b1", type: "payment", category: "charge", amount: 10_000, fee: 80, source: { id: "py_b", object: "charge", payment_intent: "pi_bounce" }))
    StripeBalanceTransaction.import!(line("txn_b2", type: "payment_failure_refund", category: "charge_failure", amount: -10_000, source: { id: "py_b", object: "charge", payment_intent: "pi_bounce" }))
    expect(StripeBalanceTransaction.where(matched: bounced).pluck(:match_status)).to eq(%w[matched matched])
    stripe_balance(funding.net - 80)
    expect(PlatformReconciliationCheck.run!.difference_cents).to eq(0)
  end

  it "takes the Stripe money a theater's balance gave up when CocoScout paid it by hand" do
    payout = OrgPayout.create!(organization: org, amount_cents: 45_000, payment_method: "check", payout_type: "custom",
                               status: "paid", paid_at: Time.current, paid_by_user: create(:user))
    expect(OrgCashEntry.find_by(source: payout).amount_cents).to eq(-45_000)
    expect(ours("paid_by_hand")).to eq(45_000)

    payout.destroy!
    expect(OrgCashEntry.where(source_type: "OrgPayout")).to be_empty
    expect(ours("paid_by_hand")).to eq(0)
  end

  it "counts only the difference when a mismatched line is explained" do
    order = sell_two_tickets
    StripeBalanceTransaction.import!(line("txn_m", type: "charge", category: "charge", amount: order.total_cents + 500, fee: 152,
                                          source: { id: "ch_m", object: "charge", payment_intent: "pi_tickets" }))
    StripeBalanceTransaction.find_by(stripe_id: "txn_m").explain!(note: "Price changed after the sale", by: create(:user))
    expect(ours("explained")).to eq(500)
  end

  it "takes back a bill's income when CocoScout refunds it" do
    bill = BillingInvoice.create!(organization: org, stripe_invoice_id: "in_jul", kind: "usage", status: "paid", amount_due_cents: 28_000,
                                  amount_paid_cents: 28_000, stripe_payment_intent_id: "pi_jul", paid_at: 2.months.ago)
    StripeBalanceTransaction.import!(line("txn_bill", type: "payment", category: "charge", amount: 28_000, fee: 224,
                                          source: { id: "py_jul", object: "charge", payment_intent: "pi_jul" }))
    StripeBalanceTransaction.import!(line("txn_refund", type: "refund", category: "refund", amount: -28_000,
                                          source: { id: "re_jul", object: "refund", charge: "py_jul", payment_intent: "pi_jul" }))

    refund = StripeBalanceTransaction.find_by(stripe_id: "txn_refund")
    expect([ refund.category, refund.match_status, refund.matched, refund.organization ]).to eq([ "billing_refund", "matched", bill, org ])
    expect(ours("usage")).to eq(0)
    expect(CocoScoutLedgerEntry.where(organization: org, entry_type: "usage").sum(:amount_cents)).to eq(0)
    stripe_balance(28_000 - 224 - 28_000)
    expect(PlatformReconciliationCheck.run!.difference_cents).to eq(0)
  end

  # A pack of emails for Newsletters paid by card (EmailPackPurchase): all of
  # it is CocoScout's, the processing is CocoScout's to bear, and a pack given
  # back takes its income with it.
  it "counts a pack of emails paid by card, and takes it back when the pack is given back" do
    producer = create(:organization, name: "Feltey Presents")
    pack = producer.follower_email_blocks.create!(bought_by: create(:user), paid_by: "card", emails: 1_000, price_cents: 1_000,
                                                  stripe_payment_intent_id: "pi_pack")
    StripeBalanceTransaction.import!(line("txn_pack", type: "charge", category: "charge", amount: 1_000, fee: 59,
                                          source: { id: "ch_pack", object: "charge", payment_intent: "pi_pack" }))

    charge = StripeBalanceTransaction.find_by(stripe_id: "txn_pack")
    expect([ charge.category, charge.match_status, charge.matched, charge.organization ]).to eq([ "email_pack", "matched", pack, producer ])
    expect(ours("newsletter_emails")).to eq(1_000)
    expect(ours("processing_cost")).to eq(-59)
    stripe_balance(1_000 - 59)
    expect(PlatformReconciliationCheck.run!.difference_cents).to eq(0)

    pack.update!(refunded_at: Time.current, stripe_refund_id: "re_pack")
    StripeBalanceTransaction.import!(line("txn_pack_back", type: "refund", category: "refund", amount: -1_000,
                                          source: { id: "re_pack", object: "refund", charge: "ch_pack", payment_intent: "pi_pack" }))
    refund = StripeBalanceTransaction.find_by(stripe_id: "txn_pack_back")
    expect([ refund.category, refund.match_status, refund.matched ]).to eq([ "email_pack_refund", "matched", pack ])
    expect(ours("newsletter_emails")).to eq(0)
    stripe_balance(-59)
    expect(PlatformReconciliationCheck.run!.difference_cents).to eq(0)
  end

  # Stripe charged October's fees on November 1 and Stars & Garters' October
  # usage bill was still unpaid: the month by month showed a $192 November
  # loss. Both are October's.
  it "dates Stripe's monthly fees and a usage bill to the month they cover, not the day the money moved" do
    travel_to Time.zone.local(2026, 11, 3, 10) do
      fee = line("txn_connect", type: "stripe_fee", category: "fee", amount: -19_390)
      fee.description = "Connect (2026-10-01 - 2026-10-31): Active Accounts"
      StripeBalanceTransaction.import!(fee)
      bill = BillingInvoice.create!(organization: org, stripe_invoice_id: "in_oct", kind: "usage", status: "paid", amount_due_cents: 15_900,
                                    amount_paid_cents: 15_900, period_start: Time.zone.local(2026, 10, 1), period_end: Time.zone.local(2026, 11, 1),
                                    finalized_at: Time.zone.local(2026, 10, 31, 20), paid_at: Time.current)
      october = Date.new(2026, 10, 1)
      expect(CocoScoutLedgerEntry.find_by(entry_type: "stripe_fee").occurred_at.to_date).to eq(Date.new(2026, 10, 31))
      expect(CocoScoutLedgerEntry.find_by(entry_type: "usage", source: bill).occurred_at.to_date).to eq(Date.new(2026, 10, 31))
      monthly = CocoScoutFinances.monthly(give_back: [])
      expect(monthly.find { |row| row[:month] == october }).to include(earned_cents: 15_900, spent_cents: 19_390)
      expect(monthly.find { |row| row[:month] == Date.new(2026, 11, 1) }).to include(earned_cents: 0, spent_cents: 0)
      # The statement still says the organization paid it in November.
      expect(OrgStatementBuilder.totals(org, Date.new(2026, 11, 1))["total_paid_cents"]).to eq(15_900)
      expect(OrgStatementBuilder.totals(org, october)["total_paid_cents"]).to eq(0)
    end
  end

  it "counts a bill as earned once it's sent, paid or not, and a second bill for the same month not at all" do
    month = { period_start: Time.zone.local(2026, 10, 1), period_end: Time.zone.local(2026, 11, 1) }
    first = BillingInvoice.create!(organization: org, stripe_invoice_id: "in_a", kind: "usage", status: "open", amount_due_cents: 15_900,
                                   amount_remaining_cents: 15_900, **month)
    second = BillingInvoice.create!(organization: org, stripe_invoice_id: "in_b", kind: "usage", status: "open", amount_due_cents: 15_900,
                                    amount_remaining_cents: 15_900, **month)
    expect(BillingInvoice.earned_unpaid).to eq([ first ])
    expect(second).to be_duplicate
    money = CocoScoutMoneyNow.new(check: nil)
    expect([ money.profit_cents, money.collected_profit_cents, money.not_collected_cents, money.unpaid_cents ]).to eq([ 15_900, 0, 15_900, 15_900 ])
    expect(money.unpaid_bills.map(&:state)).to contain_exactly(:duplicate, :due)
    expect(CocoScoutFinances.new("all_time").income_cents).to eq(15_900)
  end

  # Tim, 2026-12-20: "I want to see the views of when the money was for."
  it "counts a ticket's fees, processing, and refund in its show's month, and keeps the day it sold beside it" do
    travel_to Time.zone.local(2026, 11, 20, 10) do
      listing.show.update!(date_and_time: Time.zone.local(2026, 12, 5, 20))
      order = sell_two_tickets
      entries = CocoScoutLedgerEntry.where(source: order)
      expect(entries.map(&:entry_type)).to contain_exactly("ticket_fee", "ticket_processing", "processing_cost")
      expect(entries.map(&:applies_on).uniq).to eq([ Date.new(2026, 12, 5) ])
      expect(entries.map { |entry| entry.occurred_at.to_date }.uniq).to eq([ Date.new(2026, 11, 20) ])

      refund = TicketRefund.create!(organization: org, ticket_order: order, status: "succeeded", amount_cents: order.total_cents,
                                    org_debit_cents: order.org_net_cents, platform_fee_waived_cents: 100, stripe_refund_id: "re_dec")
      OrgCashEntry.post!(organization: org, entry_type: "ticket_refund", amount_cents: -order.org_net_cents, source: refund, description: "Refund")
      expect(CocoScoutLedgerEntry.find_by(source: refund).applies_on).to eq(Date.new(2026, 12, 5))

      expect(CocoScoutFinances.new("2026-11", give_back: []).by_type(:income)).to be_empty
      expect(CocoScoutFinances.new("2026-12", give_back: []).by_type(:income).to_h["ticket_fee"]).to eq(100)
      # This month is the whole month: November's own shows, not December's
      expect(CocoScoutFinances.new("this_month", give_back: []).entries).to be_empty
    end
  end

  # A 9 PM show on the last night of a month is that month's, wherever the server's clock is.
  it "dates a show by its own time zone" do
    org.update!(time_zone: "Pacific Time (US & Canada)")
    show = listing.show
    show.update!(date_and_time: Time.find_zone("Pacific Time (US & Canada)").local(2026, 11, 30, 21))
    expect(CocoScoutLedgerPoster.show_day(show)).to eq(Date.new(2026, 11, 30))
  end

  it "gives back the fees a ticket refund returned to the buyer" do
    order = sell_two_tickets
    refund = TicketRefund.create!(organization: org, ticket_order: order, status: "succeeded", amount_cents: order.total_cents,
                                  org_debit_cents: order.org_net_cents, platform_fee_waived_cents: 100, stripe_refund_id: "re_1")
    OrgCashEntry.post!(organization: org, entry_type: "ticket_refund", amount_cents: -order.org_net_cents, source: refund, description: "Refund")
    expect(ours("ticket_refund")).to eq(-(order.total_cents - order.org_net_cents))
  end

  describe "the morning email" do
    before { stripe_balance(0) }

    it "waits a day before raising a difference, and goes to both superadmins" do
      CocoScoutLedgerEntry.post!(source: org, entry_type: "explained", amount_cents: 100, occurred_at: Time.current)
      travel_to(Time.zone.local(2026, 10, 6, 6)) do
        expect { PlatformReconciliationJob.perform_now }.not_to have_enqueued_mail(AppMailer, :send_template)
      end
      travel_to(Time.zone.local(2026, 10, 7, 6)) do
        expect { PlatformReconciliationJob.perform_now }.to have_enqueued_mail(AppMailer, :send_template).twice
      end
    end

    it "never emails from a development machine, whose Stripe test account never matches" do
      CocoScoutLedgerEntry.post!(source: org, entry_type: "explained", amount_cents: 100, occurred_at: Time.current)
      travel_to(Time.zone.local(2026, 10, 6, 6)) { PlatformReconciliationJob.perform_now }
      allow(Rails.env).to receive(:development?).and_return(true)
      travel_to(Time.zone.local(2026, 10, 7, 6)) do
        expect { PlatformReconciliationJob.perform_now }.not_to have_enqueued_mail(AppMailer, :send_template)
      end
    end
  end

  before { allow(Stripe::BalanceTransaction).to receive(:list).and_return(double(auto_paging_each: nil)) }
end

RSpec.describe BillingInvoiceSync do
  let(:org) { create(:organization, :pro, stripe_customer_id: "cus_org", stripe_subscription_id: "sub_pro", staffing_subscription_id: "sub_usage") }

  before { org }

  it "reads a bill in the newer API's shape" do
    invoice = Stripe::Invoice.construct_from(
      id: "in_1", object: "invoice", customer: "cus_org", number: "SG-0002", status: "paid",
      amount_due: 3_500, amount_paid: 3_500, amount_remaining: 0, period_start: 1.month.ago.to_i, period_end: Time.current.to_i,
      parent: { subscription_details: { subscription: "sub_usage" } },
      payments: { data: [ { payment: { payment_intent: "pi_usage" } } ] },
      lines: { data: [ { description: "7 × active staff member", quantity: 7, amount: 3_500, pricing: { price_details: { price: "price_unknown" } } } ] },
      status_transitions: { finalized_at: 1.day.ago.to_i, paid_at: Time.current.to_i }
    )
    record = described_class.sync!(invoice)
    expect(record.attributes.slice("kind", "status", "amount_paid_cents", "stripe_payment_intent_id", "stripe_subscription_id"))
      .to eq("kind" => "usage", "status" => "paid", "amount_paid_cents" => 3_500, "stripe_payment_intent_id" => "pi_usage", "stripe_subscription_id" => "sub_usage")
    expect(record.lines.first).to include("quantity" => 7, "amount_cents" => 3_500)
    expect(CocoScoutLedgerEntry.find_by(source: record).attributes.slice("entry_type", "amount_cents")).to eq("entry_type" => "usage", "amount_cents" => 3_500)
  end

  it "knows a bank debit is on its way, when it lands, and what's been given back" do
    travel_to Time.zone.local(2026, 11, 1, 9) do
      allow(Stripe::PaymentIntent).to receive(:retrieve).with(hash_including(id: "pi_ach"))
        .and_return(Stripe::PaymentIntent.construct_from(id: "pi_ach", status: "processing",
                                                         latest_charge: { id: "py_1", created: Time.zone.local(2026, 10, 31, 20).to_i,
                                                                          payment_method_details: { type: "us_bank_account" } }))
      invoice = Stripe::Invoice.construct_from(
        id: "in_ach", object: "invoice", customer: "cus_org", status: "open", collection_method: "charge_automatically",
        amount_due: 15_900, amount_paid: 0, amount_remaining: 15_900, next_payment_attempt: nil, post_payment_credit_notes_amount: 0,
        starting_balance: 0, ending_balance: 0, payments: { data: [ { payment: { payment_intent: "pi_ach" } } ] }, lines: { data: [] },
        period_start: Time.zone.local(2026, 10, 1).to_i, period_end: Time.zone.local(2026, 11, 1).to_i,
        status_transitions: { finalized_at: Time.zone.local(2026, 10, 31, 19).to_i }
      )
      record = described_class.sync!(invoice)
      # Sat Oct 31 start: Mon, Tue, Wed, Thu.
      expect([ record.payment_status, record.collecting?, record.lands_on, record.late?(now: 10.days.from_now) ]).to eq([ "processing", true, Date.new(2026, 11, 5), false ])
      expect(record.status_label).to eq("Bank debit lands Nov 5")

      paid = described_class.sync!(Stripe::Invoice.construct_from(invoice.to_hash.merge(status: "paid", amount_paid: 15_900, amount_remaining: 0,
                                                                                         post_payment_credit_notes_amount: 2_500, starting_balance: -1_000, ending_balance: 0)))
      expect([ paid.payment_status, paid.credit_notes_cents, paid.balance_applied_cents ]).to eq([ nil, 2_500, 1_000 ])
    end
  end

  it "says when Stripe charges a bill, or that it waits to be paid" do
    travel_to Time.zone.local(2026, 11, 1, 9) do
      auto = described_class.sync!(Stripe::Invoice.construct_from(id: "in_auto", object: "invoice", customer: "cus_org", status: "open",
                                                                  collection_method: "charge_automatically", next_payment_attempt: Time.zone.local(2026, 11, 3, 10).to_i,
                                                                  amount_due: 2_000, amount_remaining: 2_000, lines: { data: [] }))
      by_hand = described_class.sync!(Stripe::Invoice.construct_from(id: "in_hand", object: "invoice", customer: "cus_org", status: "open",
                                                                     collection_method: "send_invoice", due_date: Time.zone.local(2026, 11, 15).to_i,
                                                                     amount_due: 2_000, amount_remaining: 2_000, lines: { data: [] }))
      expect([ auto.status_label, by_hand.status_label ]).to eq([ "Charges Nov 3", "Due Nov 15" ])
      expect([ auto.late?(now: 2.days.from_now), by_hand.late?(now: 10.days.from_now), by_hand.late?(now: 20.days.from_now) ]).to eq([ false, false, true ])
    end
  end

  it "reads a bill in the older shape" do
    invoice = Stripe::Invoice.construct_from(id: "in_2", object: "invoice", customer: "cus_org", status: "open", subscription: "sub_pro",
                                             payment_intent: "pi_pro", amount_due: 2_000, amount_paid: 0, amount_remaining: 2_000, lines: { data: [] })
    record = described_class.sync!(invoice)
    expect(record.attributes.slice("kind", "status", "stripe_payment_intent_id")).to eq("kind" => "pro", "status" => "open", "stripe_payment_intent_id" => "pi_pro")
    expect(CocoScoutLedgerEntry.where(source: record)).to be_empty
  end
end

RSpec.describe "Monthly statements" do
  include ActiveJob::TestHelper

  let(:owner) { create(:user, email_address: "owner@starsandgarters.com") }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: create(:production, organization: org), date_and_time: Time.zone.local(2026, 9, 20, 19, 30))) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }

  it "says what the theater paid CocoScout and what happened to its balance, and emails it once" do
    travel_to(Time.zone.local(2026, 9, 10, 12)) do
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "4" })
      TicketOrderSettlement.settle!(order)
      order.reload.update!(stripe_payment_intent_id: "pi_s", stripe_fee_cents: 260)
    end
    BillingInvoice.create!(organization: org, stripe_invoice_id: "in_u", kind: "usage", status: "paid", amount_due_cents: 3_500, amount_paid_cents: 3_500,
                           period_start: Time.zone.local(2026, 8, 1), paid_at: Time.zone.local(2026, 9, 1, 9), number: "SG-0002")

    totals = OrgStatementBuilder.totals(org, Date.new(2026, 9, 1))
    expect(totals["paid"].to_h).to include("Ticket fees (50¢ a ticket)" => 200, "Usage" => 3_500)
    expect(totals["paid_tickets"]).to eq(4)
    expect(totals["opening_cents"]).to eq(0)
    expect(totals["closing_cents"]).to eq(OrgCashEntry.balance_cents(org))
    expect(totals["bills"].sole).to include("label" => "Usage", "status" => "Paid", "amount_cents" => 3_500)

    travel_to(Time.zone.local(2026, 10, 1, 8)) do
      expect { perform_enqueued_jobs { MonthlyStatementsJob.perform_now } }.to change { ActionMailer::Base.deliveries.size }.by(1)
    end
    statement = org.org_statements.sole
    expect(statement.pdf).to be_attached
    expect(statement.emailed_at).to be_present
    mail = ActionMailer::Base.deliveries.last
    expect(mail.to).to eq([ "owner@starsandgarters.com" ])
    expect(mail.subject).to eq("Your CocoScout statement for September 2026")
    expect(mail.attachments.map(&:filename)).to include(a_string_ending_with("2026-09.pdf"))

    expect { perform_enqueued_jobs { OrgStatementJob.perform_now(org.id, "2026-09-01") } }.not_to(change { ActionMailer::Base.deliveries.size })
  end
end

RSpec.describe UsageRules do
  let(:org) { create(:organization, :pro) }
  let(:paid_role) { create(:house_role, organization: org, name: "Bartender", pay_type: "hourly", default_hourly_rate_cents: 2_000) }
  let(:unpaid_role) { create(:house_role, organization: org, name: "Greeter", pay_type: "hourly", default_hourly_rate_cents: nil) }
  let(:ruby) { create(:person, name: "Ruby Infante") }
  let(:colin) { create(:person, name: "Colin Kelty") }
  let(:phoebe) { create(:person, name: "Phoebe Davis") }

  def staff!(person, rate_cents: nil)
    create(:organization_staff_member, organization: org, person: person, hourly_rate_cents: rate_cents)
  end

  def shift!(role, person, at)
    shift = Shift.create!(organization: org, house_role: role, starts_at: at, ends_at: at + 4.hours)
    shift.shift_assignments.create!(person: person)
    shift
  end

  # Tim, 2026-10-05: charged for each month someone works a shift, once it's
  # over, in a role that pays them; to the month of the work, not the payout.
  it "counts a staff member for the month of a paid shift that's over, and nobody else" do
    staff!(ruby, rate_cents: 2_000)
    staff!(colin)
    staff!(phoebe, rate_cents: 2_000)
    shift!(paid_role, ruby, Time.zone.local(2026, 9, 27, 18))      # worked in September
    shift!(unpaid_role, colin, Time.zone.local(2026, 10, 2, 18))   # a role that pays nothing
    shift!(paid_role, phoebe, Time.zone.local(2026, 10, 20, 18))   # scheduled, not worked yet

    now = Time.zone.local(2026, 10, 5, 12)
    expect(described_class.staff(Date.new(2026, 9, 1), now: now).transform_values(&:keys)).to eq(org.id => [ ruby.id ])
    expect(described_class.staff(Date.new(2026, 10, 1), now: now)).to eq({})
    expect(described_class.staff(Date.new(2026, 10, 1), now: Time.zone.local(2026, 10, 21)).transform_values(&:keys)).to eq(org.id => [ phoebe.id ])
  end

  it "counts a flat-paid role, and not a declined shift" do
    flat = create(:house_role, organization: org, name: "Door", pay_type: "flat", default_flat_rate_cents: 5_000)
    staff!(ruby)
    staff!(colin, rate_cents: 2_000)
    shift!(flat, ruby, Time.zone.local(2026, 9, 10, 18))
    shift!(paid_role, colin, Time.zone.local(2026, 9, 11, 18)).shift_assignments.first.update!(declined_at: Time.zone.local(2026, 9, 1))
    expect(described_class.staff(Date.new(2026, 9, 1), now: Time.zone.local(2026, 10, 1)).transform_values(&:keys)).to eq(org.id => [ ruby.id ])
  end

  it "rebuilds a month counted under the old rule, and the sweep only adds" do
    staff!(ruby, rate_cents: 2_000)
    shift!(paid_role, ruby, Time.zone.local(2026, 9, 27, 18))
    StaffActivation.record!(organization: org, person: colin, month: Date.new(2026, 9, 1))

    change = UsageRebuild.run!(Date.new(2026, 9, 1), now: Time.zone.local(2026, 10, 5)).sole
    expect([ change.kind, change.added, change.removed, change.kept ]).to eq([ "staff", [ "Ruby Infante" ], [ "Colin Kelty" ], [] ])
    expect(StaffActivation.for_month(Date.new(2026, 9, 1)).pluck(:person_id)).to eq([ colin.id ])

    travel_to(Time.zone.local(2026, 10, 5, 12)) { UsageSweepJob.perform_now }
    expect(StaffActivation.for_month(Date.new(2026, 9, 1)).pluck(:person_id)).to contain_exactly(colin.id, ruby.id)

    UsageRebuild.run!(Date.new(2026, 9, 1), post: true, now: Time.zone.local(2026, 10, 5))
    expect(StaffActivation.for_month(Date.new(2026, 9, 1)).pluck(:person_id)).to eq([ ruby.id ])
  end
end

RSpec.describe UsageOverbilling do
  let(:org) { create(:organization, :pro, stripe_customer_id: "cus_sg") }
  let(:role) { create(:house_role, organization: org, name: "Booth Tech", pay_type: "hourly") }
  let(:phoebe) { create(:person, name: "Phoebe Davis") }

  it "works out what a bill should have been, and gives back the difference on that bill" do
    create(:organization_staff_member, organization: org, person: phoebe, hourly_rate_cents: 2_000)
    shift = Shift.create!(organization: org, house_role: role, starts_at: Time.zone.local(2026, 9, 12, 18), ends_at: Time.zone.local(2026, 9, 12, 22))
    shift.shift_assignments.create!(person: phoebe)
    bill = BillingInvoice.create!(organization: org, stripe_invoice_id: "in_sep", number: "SG-0002", kind: "usage", status: "paid",
                                  amount_due_cents: 20_100, amount_paid_cents: 20_100,
                                  period_start: Time.zone.local(2026, 8, 30), period_end: Time.zone.local(2026, 9, 30))
    allow(Stripe::Invoice).to receive(:retrieve).with("in_sep").and_return(Stripe::Invoice.construct_from(id: "in_sep", post_payment_credit_notes_amount: 0))
    allow(Stripe::Customer).to receive(:list_balance_transactions).and_return(double(auto_paging_each: []))

    row = described_class.rows(org).sole
    expect([ row.invoice, row.month, row.staff, row.performers, row.owed_cents, row.over_cents ])
      .to eq([ bill, Date.new(2026, 9, 1), 1, 0, 500, 19_600 ])

    expect(Stripe::CreditNote).to receive(:create)
      .with(hash_including(invoice: "in_sep", refund_amount: 19_600, lines: [ hash_including(unit_amount: 19_600, quantity: 1) ]),
            hash_including(idempotency_key: "usage-overbilled-in_sep-19600"))
      .and_return(Stripe::CreditNote.construct_from(id: "cn_1"))
    described_class.give_back!(row, how: "refund")
  end

  it "credits a bill still being collected on the customer's balance now, and names the month it covers" do
    bill = BillingInvoice.create!(organization: org, stripe_invoice_id: "in_coll", number: "SG-0003", kind: "usage", status: "open",
                                  amount_due_cents: 20_100, amount_paid_cents: 0, stripe_payment_intent_id: "pi_coll",
                                  period_start: Time.zone.local(2026, 8, 30), period_end: Time.zone.local(2026, 9, 30))
    StripeBalanceTransaction.create!(stripe_id: "txn_coll", txn_type: "payment", reporting_category: "charge", amount_cents: 20_100, net_cents: 20_000,
                                     status: "pending", available_on: Date.new(2026, 10, 7), occurred_at: Time.zone.local(2026, 9, 30),
                                     category: "billing", match_status: "matched", matched: bill)
    allow(Stripe::Invoice).to receive(:retrieve).and_return(Stripe::Invoice.construct_from(id: "in_coll"))
    allow(Stripe::Customer).to receive(:list_balance_transactions).and_return(double(auto_paging_each: []))
    expect(bill.full_title).to eq("September 2026 usage · billed Sep 30")
    expect(bill.status_label).to eq("Payment lands Oct 7")

    row = described_class.rows(org).sole
    expect([ row.charged_cents, row.over_cents ]).to eq([ 20_100, 20_100 ])
    expect(described_class.give_back!(row, how: "refund")).to be_nil
    expect(Stripe::Customer).to receive(:create_balance_transaction)
      .with("cus_sg", hash_including(amount: -20_100, metadata: hash_including(usage_overbilled_invoice: "in_coll")), anything)
    described_class.give_back!(row, how: "credit")
  end

  # Stars & Garters, October 2026: three usage subscriptions, three $159 bills.
  it "gives back a second bill for a month in full, and Finances holds it as owed back until then" do
    # October's paid work: 53 performers, $159.
    allow(UsageRules).to receive(:staff).and_return({})
    allow(UsageRules).to receive(:performers).and_return(org.id => (1..53).index_with { Time.current })
    month = { period_start: Time.zone.local(2026, 10, 1), period_end: Time.zone.local(2026, 11, 1) }
    first, second = %w[0003 0004].map do |n|
      BillingInvoice.create!(organization: org, stripe_invoice_id: "in_#{n}", number: "SG-#{n}", kind: "usage", status: "paid",
                             amount_due_cents: 15_900, amount_paid_cents: 15_900, paid_at: Time.current, **month)
    end
    allow(Stripe::Invoice).to receive(:retrieve).and_return(Stripe::Invoice.construct_from(id: "in_x", post_payment_credit_notes_amount: 0))
    allow(Stripe::Customer).to receive(:list_balance_transactions).and_return(double(auto_paging_each: []))

    rows = described_class.rows(org)
    expect(rows.find { |row| row.invoice == first }.duplicate).to be(false)
    extra = rows.find { |row| row.invoice == second }
    expect([ extra.duplicate, extra.owed_cents, extra.over_cents, extra.refundable_now? ]).to eq([ true, 0, 15_900, true ])
    expect(described_class.all_rows.map(&:invoice)).to eq([ second ])

    money = CocoScoutMoneyNow.new(check: nil)
    expect([ money.owed_back_cents, money.owed_back_paid_cents, money.profit_cents ]).to eq([ 15_900, 15_900, 15_900 ])
    expect(CocoScoutFinances.monthly.find { |row| row[:month] == Date.new(2026, 10, 1) }[:earned_cents]).to eq(15_900)

    expect(Stripe::CreditNote).to receive(:create)
      .with(hash_including(invoice: "in_0004", refund_amount: 15_900, memo: a_string_including("billed twice")), anything)
      .and_return(Stripe::CreditNote.construct_from(id: "cn_2"))
    described_class.give_back!(extra, how: "refund")
    # Given back: nothing is owed back, and until the refund's money moves
    # the credit note keeps it out of what we earned.
    expect(second.reload.credit_notes_cents).to eq(15_900)
    expect(described_class.all_rows).to be_empty
    money = CocoScoutMoneyNow.new(check: nil)
    expect([ money.owed_back_cents, money.profit_cents ]).to eq([ 0, 15_900 ])

    # The refund lands: still $159 earned, now in cash.
    StripeBalanceTransaction.create!(stripe_id: "txn_back", txn_type: "refund", reporting_category: "refund", amount_cents: -15_900, net_cents: -15_900,
                                     occurred_at: Time.current, category: "billing_refund", match_status: "matched", matched: second)
    money = CocoScoutMoneyNow.new(check: nil)
    expect([ money.owed_back_cents, money.unused_credit_cents, money.collected_profit_cents, money.profit_cents ]).to eq([ 0, 0, 15_900, 15_900 ])
  end

  it "counts credit given back as less earned on that bill, and more on the bill it pays" do
    september = BillingInvoice.create!(organization: org, stripe_invoice_id: "in_sep2", number: "SG-0002", kind: "usage", status: "paid",
                                       amount_due_cents: 20_100, amount_paid_cents: 20_100, paid_at: Time.current, credit_notes_cents: 2_500,
                                       period_start: Time.zone.local(2026, 9, 1), period_end: Time.zone.local(2026, 10, 1))
    money = CocoScoutMoneyNow.new(check: nil, give_back: [])
    expect([ september.earned_adjustment_cents, money.unused_credit_cents, money.profit_cents ]).to eq([ -2_500, 2_500, 17_600 ])

    BillingInvoice.create!(organization: org, stripe_invoice_id: "in_dec", number: "SG-0006", kind: "usage", status: "paid",
                           amount_due_cents: 13_400, amount_paid_cents: 13_400, paid_at: Time.current, balance_applied_cents: 2_500,
                           period_start: Time.zone.local(2026, 11, 1), period_end: Time.zone.local(2026, 12, 1))
    money = CocoScoutMoneyNow.new(check: nil, give_back: [])
    expect([ money.unused_credit_cents, money.profit_cents ]).to eq([ 0, 17_600 + 15_900 ])
  end
end
