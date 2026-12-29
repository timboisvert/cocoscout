# frozen_string_literal: true

require "rails_helper"

# Moving CocoScout's money from Stripe to its bank: can move (what Stripe
# can spare) and must move (what the bank needs) are two numbers, and a bill
# paid from the bank only ever raises the second (Tim, 2026-12-16).
RSpec.describe StripeWithdrawalPlan do
  include ActiveSupport::Testing::TimeHelpers

  # A Wednesday: a withdrawal made today reaches the bank Friday the 18th.
  before { travel_to Time.zone.local(2026, 12, 16, 10) }
  after { travel_back }

  let(:org) { create(:organization) }

  # Stripe has $5,250.00 available: $5,000.00 the organizations', $250.00 ours.
  def check(available: 525_000, held: 500_000, ours: 25_000, difference: 0, **details)
    PlatformReconciliation.create!(checked_at: Time.current, checked_on: Date.current, stripe_balance_cents: available, held_for_orgs_cents: held,
                                   cocoscout_cents: ours, imported_net_cents: available, difference_cents: difference,
                                   details: { stripe_available_cents: available, settling: [], orgs_below_zero_cents: 0 }.merge(details))
  end

  def earned(cents, type: "ticket_fee", on: Time.current, **attrs)
    CocoScoutLedgerEntry.create!(entry_type: type, amount_cents: cents, occurred_at: on, **attrs)
  end

  def fee(cents, month:, name: "Connect")
    description = name == "Connect" ? "Connect (#{month.iso8601} - #{month.end_of_month.iso8601}): Active Account Billing" : "#{name} - Usage Fee (#{(month + 4).iso8601})"
    earned(-cents, type: "stripe_fee", on: (month + 14).in_time_zone, description: description)
  end

  def bill(cents, on, vendor: "Amazon", **attrs)
    CompanyExpense.create!({ vendor: vendor, bill_total_cents: cents, period_month: on.beginning_of_month, billed_on: on, confirmed_at: Time.current }.merge(attrs))
  end

  def bank(balance: 0, least: 0, through: Date.new(2027, 1, 11))
    CompanyBank.save!(balance_cents: balance, least_cents: least, through_on: through)
  end

  def plan(row = PlatformReconciliation.latest)
    described_class.new(money: CocoScoutMoneyNow.new(check: row, give_back: []))
  end

  def take_away(the_plan, label) = the_plan.can.lines.find { |line| line.label.start_with?(label) }&.cents

  describe "can move and must move together" do
    before do
      check
      earned(25_000)
    end

    it "raises must move with a bill, and never changes can move" do
      bank(balance: 10_000)
      expect([ plan.can.cents, plan.must.cents, plan.state, plan.suggested_cents ]).to eq([ 25_000, 0, :choice, nil ])

      CompanyUpcomingBill.create!(vendor: "Amazon", amount_cents: 22_000, due_on: Date.new(2027, 1, 2))
      expect([ plan.can.cents, plan.must.cents, plan.state, plan.suggested_cents ]).to eq([ 25_000, 12_000, :covered, 12_000 ])

      bank(balance: 10_000, least: 5_000)
      expect([ plan.can.cents, plan.must.cents ]).to eq([ 25_000, 17_000 ])
    end

    it "moves what it can and names the shortfall when the bank needs more" do
      bank(balance: 0)
      CompanyUpcomingBill.create!(vendor: "Amazon", amount_cents: 40_000, due_on: Date.new(2027, 1, 2))
      expect([ plan.state, plan.suggested_cents, plan.shortfall_cents ]).to eq([ :partly, 25_000, 15_000 ])

      # Nothing to spare: the whole need is the shortfall.
      earned(-25_000, type: "payout_to_bank", on: 1.year.ago)
      expect([ plan.can.cents, plan.state, plan.shortfall_cents ]).to eq([ 0, :none, 40_000 ])
    end

    it "says what later money could cover a shortfall, by the day it could reach the bank" do
      check_row = PlatformReconciliation.latest
      check_row.update!(details: check_row.details.merge("settling" => [ { "on" => "2026-12-17", "cents" => 5_000, "orgs_cents" => 4_000, "waiting_cents" => 0 } ]))
      expect(plan.later.map { |row| [ row.cents, row.in_bank_on ] }).to eq([ [ 1_000, Date.new(2026, 12, 21) ] ])
    end

    it "gives no must move, and assumes nothing, when something hasn't been entered" do
      expect([ plan.state, plan.must.cents, plan.shortfall_cents, plan.can.cents ]).to eq([ :unknown, nil, 0, 25_000 ])
      expect(plan.must.missing).to eq(%i[balance least through])
      expect(plan.short_before_it_arrives_cents).to be_nil

      bank(balance: 10_000, least: nil)
      expect([ plan.must.missing, plan.must.cents ]).to eq([ [ :least ], nil ])
      # $0 is an answer.
      bank(balance: 10_000, least: 0)
      expect([ plan.must.missing, plan.must.cents ]).to eq([ [], 0 ])
    end

    it "says when a bill leaves the bank before a withdrawal made today arrives" do
      bank(balance: 3_000)
      CompanyUpcomingBill.create!(vendor: "Amazon", amount_cents: 13_000, due_on: Date.new(2027, 1, 2))
      expect([ plan.arrives_on, plan.bills_first, plan.short_before_it_arrives_cents ]).to eq([ Date.new(2026, 12, 18), [], 0 ])

      CompanyUpcomingBill.create!(vendor: "Anthropic", amount_cents: 11_500, due_on: Date.new(2026, 12, 17))
      expect(plan.bills_first.map(&:vendor)).to eq([ "Anthropic" ])
      expect(plan.short_before_it_arrives_cents).to eq(8_500)
      # The bank still needs all of it, and can move hasn't changed.
      expect([ plan.must.cents, plan.can.cents ]).to eq([ 21_500, 25_000 ])
    end
  end

  describe "can move" do
    it "never counts card processing twice, and takes Stripe's later fees away once" do
      check
      earned(40_000)
      earned(-1_400, type: "processing_cost")
      fee(13_600, month: Date.new(2026, 11, 1))
      fee(400, month: Date.new(2026, 11, 1), name: "Billing")
      # What's ours already has the processing and November's fees out of it.
      expect(CocoScoutMoneyNow.new(check: nil).ours_in_stripe_cents).to eq(24_600)
      PlatformReconciliation.latest.update!(cocoscout_cents: 24_600, held_for_orgs_cents: 500_400)

      expect(take_away(plan, "Stripe's own fees")).to eq(-14_000)
      expect(plan.can.cents).to eq(24_600 - 14_000)

      # Some of December's is taken: only the rest is still to come.
      fee(100, month: Date.new(2026, 12, 1), name: "Billing")
      expect(take_away(plan, "Stripe's own fees")).to eq(-13_900)
      fee(13_700, month: Date.new(2026, 12, 1))
      expect(take_away(plan, "Stripe's own fees")).to eq(-300)
    end

    it "still counts last month's Connect fee in the hours before Stripe takes it" do
      travel_to Time.zone.local(2027, 1, 1, 0, 10)
      check
      earned(25_000)
      fee(10_000, month: Date.new(2026, 11, 1))
      expect(take_away(plan, "Stripe's own fees")).to eq(-20_000)
      expect(plan.can.fees.detail).to include("December's hasn't been taken yet")

      fee(11_000, month: Date.new(2026, 12, 1))
      expect(take_away(plan, "Stripe's own fees")).to eq(-11_000)
    end

    it "leaves the organizations' whole share, less only what of it is still settling" do
      # $30.00 of the $50.00 settling is theirs; $20.00 is our fees on it.
      check(available: 520_000, settling: [ { on: "2026-12-17", cents: 5_000, orgs_cents: 3_000, waiting_cents: 0 } ])
      earned(25_000)
      expect(take_away(plan, "Organizations' money")).to eq(-497_000)
      expect([ plan.can.cents, plan.can.arriving_cents ]).to eq([ 23_000, 2_000 ])
    end

    it "never counts money that came in after the check as already settling" do
      check(available: 522_000, stripe_pending_cents: 3_000, settling: [ { on: "2026-12-17", cents: 5_000, orgs_cents: 5_000, waiting_cents: 0 } ])
      earned(25_000)
      expect([ take_away(plan, "Organizations' money"), plan.can.cents ]).to eq([ -497_000, 25_000 ])
    end

    it "doesn't let one organization below zero lower what the others are owed" do
      check(held: 490_000, ours: 35_000, orgs_below_zero_cents: 10_000)
      earned(35_000)
      expect(take_away(plan, "Organizations' money")).to eq(-500_000)
      expect(plan.can.cents).to eq(25_000)
    end

    it "takes away a bank's inquiry, but not a dispute Stripe has already taken" do
      check
      earned(25_000)
      order = create(:ticket_order, ticket_listing: create(:ticket_listing, organization: org))
      dispute = ChargeDispute.create!(organization: org, source: order, stripe_dispute_id: "dp_1", status: "under_review", amount_cents: 5_000)
      expect([ take_away(plan, "Disputes"), plan.can.cents ]).to eq([ 0, 25_000 ])

      dispute.update!(status: "warning_needs_response")
      expect([ take_away(plan, "Disputes"), plan.can.cents ]).to eq([ -6_500, 18_500 ])
      # Our records take nothing for an inquiry either, so money they can't
      # explain is something else, and is taken away as well.
      PlatformReconciliation.latest.update!(difference_cents: 6_500)
      expect(plan.can.cents).to eq(12_000)
    end

    it "takes away money our records can't explain, and a withdrawal made since the check" do
      check(available: 527_000, difference: 2_000)
      earned(25_000)
      expect([ plan.can.cents, plan.can.records_differ? ]).to eq([ 25_000, true ])

      earned(-10_000, type: "payout_to_bank")
      expect(plan.can.cents).to eq(15_000)
    end

    it "knows nothing until Stripe has given its available balance" do
      expect([ plan(nil).state, plan(nil).can.cents ]).to eq([ :unasked, nil ])
      check(stripe_available_cents: nil)
      expect(plan.state).to eq(:unasked)
    end
  end

  describe "must move" do
    it "carries each monthly vendor's last bill forward until the real one comes" do
      bill(13_900, Date.new(2026, 11, 1))
      december = bill(13_500, Date.new(2026, 12, 1))
      # Paid back to Tim: only CocoScout's share leaves the bank, on the 1st.
      bill(18_000, Date.new(2026, 10, 20), vendor: "Anthropic", share_percent: 50, paid_by: "reimbursed")
      bill(20_000, Date.new(2026, 11, 20), vendor: "Anthropic", share_percent: 50, paid_by: "reimbursed")
      # Once, and one that stopped months ago.
      bill(9_900, Date.new(2026, 12, 5), vendor: "Apple")
      bill(900, Date.new(2026, 4, 27), vendor: "GitHub")
      bill(900, Date.new(2026, 5, 27), vendor: "GitHub")
      bank(balance: 0)

      rows = -> { plan(nil).must.bills.map { |row| [ row.vendor, row.cents, row.due_on, row.kind ] } }
      expect(rows.call).to eq([ [ "Amazon", 13_500, Date.new(2027, 1, 1), :expected ], [ "Anthropic", 10_000, Date.new(2027, 1, 1), :expected ] ])

      correction = CompanyUpcomingBill.create!(vendor: "Amazon", amount_cents: 15_000, due_on: Date.new(2027, 1, 3), expected_from: december, expected_on: Date.new(2027, 1, 1))
      expect(rows.call.last).to eq([ "Amazon", 15_000, Date.new(2027, 1, 3), :corrected ])
      travel_to Time.zone.local(2027, 1, 2, 10)
      bank(balance: 0)
      expect(rows.call).to eq([ [ "Amazon", 15_000, Date.new(2027, 1, 3), :corrected ] ])

      correction.update!(removed_at: Time.current, due_on: Date.new(2027, 1, 1))
      expect(rows.call).to be_empty

      # January's bill arrives: it counts as it is, and what was expected goes.
      bill(14_200, Date.new(2027, 1, 2))
      expect(rows.call).to eq([ [ "Amazon", 14_200, Date.new(2027, 1, 2), :received ] ])
    end

    it "counts a bill Tim paid on the 1st, when the bank pays him back, even once it's on the Costs page" do
      bill(20_000, Date.new(2026, 11, 20), vendor: "Anthropic", share_percent: 50, paid_by: "reimbursed", paid_on: Date.new(2026, 11, 20))
      travel_to Time.zone.local(2026, 12, 22, 10)
      bill(23_000, Date.new(2026, 12, 20), vendor: "Anthropic", share_percent: 50, paid_by: "reimbursed", paid_on: Date.new(2026, 12, 20))
      bank(balance: 0, through: Date.new(2027, 2, 5))
      expect(plan(nil).must.bills.map { |row| [ row.cents, row.due_on, row.kind ] })
        .to eq([ [ 11_500, Date.new(2027, 1, 1), :received ], [ 11_500, Date.new(2027, 2, 1), :expected ] ])
    end

    it "counts a bill due since the balance was entered, and a withdrawal still on its way" do
      bank(balance: 20_000)
      CompanyUpcomingBill.create!(vendor: "Amazon", amount_cents: 13_000, due_on: Date.new(2026, 12, 17))
      travel_to Time.zone.local(2026, 12, 18, 10)
      StripeBalanceTransaction.create!(stripe_id: "txn_p", txn_type: "payout", reporting_category: "payout", amount_cents: -4_000, net_cents: -4_000,
                                       occurred_at: Time.current, status: "available", category: "payout_to_bank", match_status: "matched")
      expect(plan(nil).must).to have_attributes(bills_cents: 13_000, on_the_way_cents: 4_000, in_bank_cents: 24_000)
      # It gets there Tuesday.
      expect([ plan(nil).must.bank_on(Date.new(2026, 12, 21)), plan(nil).must.bank_on(Date.new(2026, 12, 22)) ]).to eq([ 7_000, 11_000 ])
    end

    it "stops counting a withdrawal as on its way once it is marked as already in the balance" do
      travel_to Time.zone.local(2026, 12, 18, 10)
      bank(balance: 24_000)
      line = StripeBalanceTransaction.create!(stripe_id: "txn_a", txn_type: "payout", reporting_category: "payout", amount_cents: -4_000, net_cents: -4_000,
                                              occurred_at: Time.current, status: "available", category: "payout_to_bank", match_status: "matched")
      expect(plan(nil).must).to have_attributes(on_the_way_cents: 4_000, in_bank_cents: 28_000)

      CompanyBank.arrived!(line.id)
      must = plan(nil).must
      expect(must).to have_attributes(on_the_way_cents: 0, in_bank_cents: 24_000)
      expect(must.arrived_lines.map { |_, cents, marked| [ cents, marked ] }).to eq([ [ 4_000, line ] ])

      CompanyBank.not_arrived!(line.id)
      expect(plan(nil).must.on_the_way_cents).to eq(4_000)
    end

    it "looks ahead to when a withdrawal of the next usage bills could reach the bank" do
      money = CocoScoutMoneyNow.new(check: nil, give_back: [])
      must = BankMustMove.new(money: money)
      expect(must.through).to be_nil

      # Billed January 1, landed January 7, and in the bank January 11.
      allow(money).to receive(:usage_so_far_cents).and_return(5_000)
      expect(BankMustMove.new(money: money)).to have_attributes(usage_lands_on: Date.new(2027, 1, 7), through: Date.new(2027, 1, 11))

      CompanyBank.save!(balance_cents: 0, least_cents: 0, through_on: Date.new(2026, 12, 31))
      expect(BankMustMove.new(money: money).through).to eq(Date.new(2026, 12, 31))
      # A day that has passed goes back to the one worked out.
      travel_to Time.zone.local(2027, 1, 2, 10)
      expect(BankMustMove.new(money: CocoScoutMoneyNow.new(check: nil, give_back: [])).chosen_through).to be_nil
    end
  end

  # The top of Finances: the bills day by day, and what to withdraw by when
  # (Tim, 2026-12-17).
  describe BankTimeline do
    def timeline
      money = CocoScoutMoneyNow.new(check: PlatformReconciliation.latest, give_back: [])
      BankTimeline.new(plan: StripeWithdrawalPlan.new(money: money), money: money)
    end

    # Amazon takes $135.13 on January 1, Tim is paid back $115.00 for Claude
    # that day, and Mailgun takes $18.54 on January 7.
    def bills_coming
      bill(13_900, Date.new(2026, 11, 1))
      bill(13_513, Date.new(2026, 12, 1))
      bill(18_000, Date.new(2026, 10, 20), vendor: "Anthropic", description: "Claude", share_percent: 50, paid_by: "reimbursed")
      bill(23_000, Date.new(2026, 11, 20), vendor: "Anthropic", description: "Claude", share_percent: 50, paid_by: "reimbursed")
      CompanyUpcomingBill.create!(vendor: "Mailgun", amount_cents: 1_854, due_on: Date.new(2027, 1, 7))
    end

    it "says how much to withdraw, and the last day that gets it there before the first bill" do
      check
      earned(25_000)
      bills_coming
      bank(balance: 12_577, least: 10_000)
      expect(timeline).to have_attributes(state: :withdraw, need_cents: 24_290, suggested_cents: 24_290, covers_everything?: true, needed_on: Date.new(2027, 1, 1),
                                          withdraw_on: Date.new(2026, 12, 29), late?: false, waiting: [], short_cents: 0, dips_to: nil)
      expect(timeline.rows.map { |row| [ row.on, row.kind, row.after_cents ] }).to eq(
        [ [ Date.new(2026, 12, 16), :today, 12_577 ], [ Date.new(2026, 12, 29), :withdraw, nil ], [ Date.new(2026, 12, 31), :arrives, 36_867 ],
          [ Date.new(2027, 1, 1), :bill, 23_354 ], [ Date.new(2027, 1, 1), :bill, 11_854 ], [ Date.new(2027, 1, 7), :bill, 10_000 ] ]
      )
      expect(timeline.rows.filter_map { |row| row.label if row.kind == :bill }).to eq([ "Amazon takes its payment", "Pay yourself back for Claude", "Mailgun takes its payment" ])
    end

    it "withdraws what can move, pays the bills that take their own payment, and has paying Tim back wait" do
      check(available: 506_982, ours: 6_982)
      earned(6_982)
      bills_coming
      bank(balance: 12_577, least: 10_000)
      expect(timeline).to have_attributes(state: :withdraw, need_cents: 24_290, suggested_cents: 6_982, covers_everything?: false, withdraw_on: Date.new(2026, 12, 29), short_cents: 0)
      expect(timeline.waiting.map(&:vendor)).to eq([ "Anthropic" ])
      expect(timeline.dips_to).to have_attributes(on: Date.new(2027, 1, 7), after_cents: 4_192)
      expect(timeline.rows.map { |row| [ row.on, row.kind, row.after_cents ] }.last(3)).to eq(
        [ [ Date.new(2027, 1, 1), :bill, 6_046 ], [ Date.new(2027, 1, 7), :bill, 4_192 ], [ nil, :pay_back, nil ] ]
      )
    end

    it "says so when a withdrawal made today gets there after the bill, and how far short the bank is" do
      check
      earned(25_000)
      bank(balance: 3_000)
      CompanyUpcomingBill.create!(vendor: "Amazon", amount_cents: 20_000, due_on: Date.new(2026, 12, 17))
      expect(timeline).to have_attributes(state: :withdraw, suggested_cents: 17_000, withdraw_on: Date.new(2026, 12, 16), late?: true, short_cents: 17_000)
      expect(timeline.bank_day_before(timeline.short_row.on)).to eq(Date.new(2026, 12, 16))
    end

    it "has nothing to withdraw when the bank covers it all, and no number without the bank's balance" do
      check
      earned(25_000)
      bills_coming
      expect(timeline).to have_attributes(state: :no_balance, suggested_cents: nil)
      expect(timeline.rows.map(&:after_cents).compact).to be_empty
      bank(balance: 50_000, least: 10_000)
      expect(timeline).to have_attributes(state: :nothing, need_cents: 0, suggested_cents: nil)
      # Nothing can move, and the bank needs some.
      bank(balance: 0)
      earned(-25_000, type: "payout_to_bank", on: 1.year.ago)
      expect(timeline.state).to eq(:stuck)
    end

    it "never counts a weekend or a bank holiday as a day money moves" do
      money = CocoScoutMoneyNow.new(check: nil, give_back: [])
      expect(money.business_days_after(Date.new(2026, 12, 24), 2)).to eq(Date.new(2026, 12, 29))
      expect(money.business_days_after(Date.new(2026, 12, 30), 2)).to eq(Date.new(2027, 1, 4))
      expect([ BankHolidays.open?(Date.new(2027, 1, 1)), BankHolidays.open?(Date.new(2027, 7, 5)), BankHolidays.open?(Date.new(2026, 12, 28)) ]).to eq([ false, false, true ])
    end
  end

  describe StripeSettling do
    def line(id, record, cents, fee: 0, on: Date.new(2026, 12, 18))
      StripeBalanceTransaction.create!(stripe_id: id, txn_type: "charge", reporting_category: "charge", amount_cents: cents, fee_cents: fee, net_cents: cents - fee,
                                       occurred_at: Time.current, available_on: on, status: "pending", category: "ticket_order", match_status: "matched", matched: record)
    end

    it "splits a checkout's charge across everything it paid for, and leaves a bank debit to nobody" do
      listing = create(:ticket_listing, organization: org)
      purchase = TicketPurchase.create!(organization: org)
      orders = Array.new(2) { create(:ticket_order, ticket_listing: listing, organization: org, ticket_purchase: purchase) }
      orders.each { |order| OrgCashEntry.post!(organization: org, entry_type: "ticket_sale", amount_cents: 2_000, source: order) }
      line("txn_two", orders.first, 4_300, fee: 155)
      top_up = BalanceTopUp.create!(organization: org, amount_cents: 10_000, status: "pending", stripe_payment_intent_id: "pi_top")
      line("txn_top", top_up, 10_000, fee: 80, on: Date.new(2026, 12, 22))

      days = described_class.days
      expect(days.map { |day| [ day.on.day, day.cents, day.orgs_cents, day.waiting_cents, day.ours_cents ] }).to eq([ [ 18, 4_145, 4_000, 0, 145 ], [ 22, 9_920, 0, 9_920, 0 ] ])

      allow(Stripe::Balance).to receive(:retrieve).and_return(
        Stripe::Balance.construct_from(available: [ { amount: 0, currency: "usd" } ], pending: [ { amount: 14_065, currency: "usd" } ])
      )
      expect(described_class.from_check(PlatformReconciliationCheck.run!)).to eq(days)
    end
  end
end
