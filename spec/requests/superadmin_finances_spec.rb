# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Superadmin Finances - Org Payouts", type: :request do
  let(:superadmin_user) { create(:user, email_address: "boisvert@gmail.com", password: "Password123!") }
  let(:regular_user) { create(:user, password: "Password123!") }

  let(:organization) { create(:organization) }
  let(:production) { create(:production, organization: organization) }
  let(:course_offering) { create(:course_offering, production: production) }

  def sign_in_as_superadmin
    post handle_signin_path, params: { email_address: superadmin_user.email_address, password: "Password123!" }
  end

  def sign_in_as_regular
    post handle_signin_path, params: { email_address: regular_user.email_address, password: "Password123!" }
  end

  describe "the Finances pages" do
    before { sign_in_as_superadmin }

    it "says in words when CocoScout is short, never as a minus sign" do
      PlatformReconciliation.create!(checked_at: Time.current, checked_on: Date.current, stripe_balance_cents: 100_000,
                                     held_for_orgs_cents: 130_985, cocoscout_cents: -30_985, imported_net_cents: 100_000, difference_cents: 0)
      CocoScoutLedgerEntry.create!(entry_type: "funding_cost", amount_cents: -50_000, occurred_at: Time.current)
      get finances_path
      expect(response.body).to include("CocoScout is short", "What to do about it", "short until we add money or earn more", "Add $500.00 from our bank",
                                       "$1,309.85 of it held for organizations")
      expect(response.body).not_to include("-$309.85", "-$500.00", "theater")
      own = Nokogiri::HTML(response.body).at_css("[data-own-money]").text.squish
      expect(own).to include("CocoScout's own money in Stripe None", "Ours: none", "Stripe holds $500.00 less than the organizations' balances add up to",
                             "Nothing in Stripe is ours right now.", "In Stripe Short $500.00", "CocoScout has Short $500.00")
      get finances_profit_path(period: "all_time")
      expect(response.body).to include("Spent more than earned", "$500.00 spent against $0.00 earned")
      expect(response.body).not_to include("-$500.00", "theater")
      # This month's tile is what the month will likely end at (Tim, 2026-12-20)
      get finances_profit_path
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-month-end]").text.squish).to include("Likely loss by #{Date.current.end_of_month.strftime('%B %-d')}", "Short $500.00 so far")
      # How it's worked out is in its window
      expect(page.at_css("[data-month-end]").text).not_to include("An estimate")
      expect(page.at_css("#month-end [data-month-end-lines]").text.squish).to include("Profit so far", "short $500.00", "Likely loss", "An estimate. Tickets go by")
    end

    it "says what's ours to withdraw, what's owed to us, and where each stream's profit comes from" do
      PlatformReconciliation.create!(checked_at: Time.current, checked_on: Date.current, stripe_balance_cents: 500_000, held_for_orgs_cents: 493_000,
                                     cocoscout_cents: 7_000, imported_net_cents: 500_000, difference_cents: 0,
                                     details: { "stripe_available_cents" => 12_000, "stripe_pending_cents" => 488_000,
                                                "settling" => [ { "on" => Date.tomorrow.iso8601, "cents" => 488_000, "orgs_cents" => 488_000, "waiting_cents" => 0 } ] })
      CocoScoutLedgerEntry.create!(entry_type: "ticket_fee", amount_cents: 15_000, occurred_at: Time.current, organization: organization)
      CocoScoutLedgerEntry.create!(entry_type: "ticket_processing", amount_cents: 9_000, occurred_at: Time.current, organization: organization)
      CocoScoutLedgerEntry.create!(entry_type: "processing_cost", amount_cents: -8_000, occurred_at: Time.current, source_type: "TicketOrder", source_id: 1)
      CocoScoutLedgerEntry.create!(entry_type: "stripe_fee", amount_cents: -6_000, occurred_at: Time.current,
                                   description: "Connect (2026-10-01 - 2026-10-31): Active Accounts")
      CocoScoutLedgerEntry.create!(entry_type: "payout_to_bank", amount_cents: -5_000, occurred_at: 2.days.ago)
      late = BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_late", kind: "usage", status: "open", amount_due_cents: 4_200,
                                    amount_remaining_cents: 4_200, finalized_at: 10.days.ago, created_at: 10.days.ago, period_start: 40.days.ago)
      # Paid now, not an hour ago: in the first hour of a month, an hour ago
      # is last month, and the page opens on this month's profit.
      BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_paid", kind: "pro", status: "paid", amount_due_cents: 2_000,
                             amount_paid_cents: 2_000, finalized_at: Time.current, paid_at: Time.current)

      get finances_path
      body = response.body
      # Profit $120 (the paid Pro bill counts), $50 already at the bank: $70 ours; Stripe has $120 available, $50 of it the organizations'.
      expect(body).to include("Can move", "What the bank needs", "Where these numbers come from", "Profit since we started", "already gone to our bank", "Ours, still in Stripe")
      expect(body).to include("$70.00 can move, $0.00 still arriving")
      # The late bill is earned, just not collected: $162 profit, $42 of it still to collect.
      expect(body).to include("$162.00", "Less bills sent, not collected yet")
      expect(body).to include("Owed to us", "Late", late.title, "$42.00", "Bills not yet paid")
      # Where the profit comes from is on Profit now (Tim, 2026-12-12).
      expect(body).not_to include("Month by month", "Went on to Stripe")
      expect(body).to include(finances_profit_path)

      get finances_profit_path
      body = response.body
      expect(body).to include("Pro bills paid", "Since we started", "$120.00")
      expect(body).to include("Tickets", "50¢ ticket fees (300 tickets)", "$150.00", "card processing on tickets", "less $80.00", "We kept", "$160.00")
      expect(body).to include("platform fees", "Stripe: Connect: Active Accounts", "Cost us", "$60.00")
      # Stripe's fees are their own kind of cost: $240 earned, $140 of it went on to Stripe.
      expect(body).to include("Went on to Stripe", "$140.00", "Left after Stripe", "Building and running", "To Stripe")
      expect(body).to include("Month by month", "Bills sent in this period", "Pro plan", "Paid")
    end

    it "shows CocoScout's own money, apart from the organizations'" do
      # A ticket's fee is counted in the month of its show, and the factory's
      # show is a week away: from the 10th, that is this month on any day
      # this runs (it failed in the last week of December 2026).
      travel_to Time.current.beginning_of_month + 9.days + 12.hours
      listing = create(:ticket_listing, organization: organization)
      tier = listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60)
      order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "2" })
      order.update!(buyer_name: "Avery", buyer_email: "avery@example.com")
      TicketOrderSettlement.settle!(order, payment_intent_id: "pi_1", charge_id: "ch_1")

      get finances_profit_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Tickets", "50¢ ticket fees (2 tickets)", "$1.00", "Who paid us", organization.name)

      get finances_path(period: "this_month", format: :csv)
      expect(response.media_type).to eq("text/csv")
      expect(response.body).to include("Ticket fees (50¢ a ticket)", organization.name, "1.00")
    end

    it "lists every bill that charged too much, when it can be refunded, and refunds it from the page" do
      allow(UsageRules).to receive(:staff).and_return({})
      allow(UsageRules).to receive(:performers).and_return(organization.id => (1..53).index_with { Time.current })
      organization.update!(stripe_customer_id: "cus_sg")
      month = { period_start: Time.zone.local(2026, 10, 1), period_end: Time.zone.local(2026, 11, 1) }
      BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_a", number: "SG-0003", kind: "usage", status: "paid",
                             amount_due_cents: 15_900, amount_paid_cents: 15_900, paid_at: Time.current, **month)
      paid_twice = BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_b", number: "SG-0004", kind: "usage", status: "paid",
                                          amount_due_cents: 15_900, amount_paid_cents: 15_900, paid_at: Time.current, **month)
      landing = BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_c", number: "SG-0005", kind: "usage", status: "open",
                                       amount_due_cents: 15_900, amount_remaining_cents: 15_900, payment_status: "processing",
                                       payment_method_type: "us_bank_account", payment_started_at: Time.zone.local(2026, 10, 31, 20), **month)

      get finances_path
      expect(response.body).to include("Charged too much (2)", "SG-0004", "SG-0005", "A second bill for October", "Paid, so it can be given back now",
                                       "Its payment is still landing, about Nov 5", "Give back after Nov 5", "Credit next bill", "Plus what we owe back")
      expect(response.body).not_to include("Refund all", "Credit all")

      allow(Stripe::Invoice).to receive(:retrieve).and_return(Stripe::Invoice.construct_from(id: "in_b", post_payment_credit_notes_amount: 0))
      allow(Stripe::Customer).to receive(:list_balance_transactions).and_return(double(auto_paging_each: []))
      expect(Stripe::CreditNote).to receive(:create).with(hash_including(invoice: "in_b", refund_amount: 15_900), anything)
                                                    .and_return(Stripe::CreditNote.construct_from(id: "cn_1"))
      post finances_give_back_path(paid_twice), params: { how: "refund" }
      expect(flash[:notice]).to include("Refunded $159.00", organization.name, "SG-0004")
      expect(paid_twice.reload.credit_notes_cents).to eq(15_900)

      post finances_give_back_path(landing)
      expect(flash[:alert]).to include("be given back yet", "still landing (about Nov 5)")
    end

    it "refunds every bill that can go now with one button" do
      allow(UsageRules).to receive(:staff).and_return({})
      allow(UsageRules).to receive(:performers).and_return(organization.id => (1..53).index_with { Time.current })
      organization.update!(stripe_customer_id: "cus_sg")
      month = { period_start: Time.zone.local(2026, 10, 1), period_end: Time.zone.local(2026, 11, 1), paid_at: Time.current }
      bills = %w[3 4 5].map do |n|
        BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_#{n}", number: "SG-000#{n}", kind: "usage", status: "paid",
                               amount_due_cents: 15_900, amount_paid_cents: 15_900, **month)
      end
      get finances_path
      expect(response.body).to include("Credit all 2 ($318.00)", "Refund all 2")
      expect { post finances_give_back_all_path, params: { how: "refund" } }.to have_enqueued_job(UsageGiveBackJob).exactly(2).times
      expect(UsageGiveBackJob).to have_been_enqueued.with(bills[1].id, "refund")
      expect(flash[:notice]).to include("Refunding 2 bills ($318.00)")

      expect { post finances_give_back_all_path, params: { how: "credit" } }.to have_enqueued_job(UsageGiveBackJob).with(bills[2].id, "credit")
      expect(flash[:notice]).to include("Crediting 2 bills ($318.00)")
    end

    it "credits a bill that charged too much on the organization's next bills" do
      allow(UsageRules).to receive(:staff).and_return({})
      allow(UsageRules).to receive(:performers).and_return(organization.id => (1..53).index_with { Time.current })
      organization.update!(stripe_customer_id: "cus_sg")
      month = { period_start: Time.zone.local(2026, 9, 1), period_end: Time.zone.local(2026, 10, 1) }
      september = BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_sep", number: "SG-0002", kind: "usage", status: "paid",
                                         amount_due_cents: 20_100, amount_paid_cents: 20_100, paid_at: Time.current, **month)
      allow(Stripe::Invoice).to receive(:retrieve).and_return(Stripe::Invoice.construct_from(id: "in_sep", post_payment_credit_notes_amount: 0))
      allow(Stripe::Customer).to receive(:list_balance_transactions).and_return(double(auto_paging_each: []))
      expect(Stripe::CreditNote).to receive(:create).with(hash_including(invoice: "in_sep", credit_amount: 4_200), anything)
                                                    .and_return(Stripe::CreditNote.construct_from(id: "cn_c"))
      post finances_give_back_path(september), params: { how: "credit" }
      expect(flash[:notice]).to include("Credited $42.00", "next bills", "SG-0002")
      expect(september.reload.credit_notes_cents).to eq(4_200)
      # Credit we've given and no bill has used yet stays out of what's ours to withdraw.
      expect(CocoScoutMoneyNow.new(check: nil).unused_credit_cents).to eq(4_200)
    end

    it "explains being short: what's coming in, what's left, and how to close it" do
      PlatformReconciliation.create!(checked_at: Time.current, checked_on: Date.current, stripe_balance_cents: 232_106, held_for_orgs_cents: 249_947,
                                     cocoscout_cents: -17_841, imported_net_cents: 232_106, difference_cents: 0, details: { "stripe_available_cents" => 114_187 })
      CocoScoutLedgerEntry.create!(entry_type: "payout_to_bank", amount_cents: -17_841, occurred_at: 1.month.ago)
      # 100 tickets in the last 90 days left us $49 after Stripe's processing.
      CocoScoutLedgerEntry.create!(entry_type: "ticket_fee", amount_cents: 5_000, occurred_at: 1.week.ago, organization: organization)
      CocoScoutLedgerEntry.create!(entry_type: "processing_cost", amount_cents: -100, occurred_at: 1.week.ago, source_type: "TicketOrder", source_id: 1)
      CocoScoutLedgerEntry.create!(entry_type: "payout_to_bank", amount_cents: -4_900, occurred_at: 1.week.ago)
      BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_oct", number: "SG-0003", kind: "usage", status: "open",
                             amount_due_cents: 15_900, amount_remaining_cents: 15_900, payment_status: "processing", payment_method_type: "us_bank_account",
                             payment_started_at: Time.zone.local(2026, 10, 31, 20), finalized_at: Time.zone.local(2026, 10, 31, 19),
                             period_start: Time.zone.local(2026, 10, 1), period_end: Time.zone.local(2026, 11, 1))
      get finances_path
      body = response.body
      expect(body).to include("CocoScout is short $178.41", "Coming in", "October 2026 usage · lands about Thu Nov 5", "$159.00",
                              "still $19.41 short", "Add $20.00 from our bank", "To be even today", "add $179.00",
                              "About 40 more tickets", "Or leave it", "Nothing can move right now")
    end

    it "adds money from CocoScout's bank to Stripe" do
      expect(Stripe::Topup).to receive(:create).with(hash_including(amount: 2_000, currency: "usd"), hash_including(:idempotency_key))
                                               .and_return(Stripe::Topup.construct_from(id: "tu_1", expected_availability_date: Time.zone.local(2026, 11, 9).to_i))
      expect { post finances_add_funds_path, params: { amount: "$20.00" } }.to have_enqueued_job(PlatformCheckNowJob)
      expect(flash[:notice]).to include("Adding $20.00 from CocoScout's bank", "Nov 9")

      post finances_add_funds_path, params: { amount: "0.50" }
      expect(flash[:alert]).to include("Add between $1")
    end

    describe "withdrawing to CocoScout's bank" do
      # Stripe holds $5,250.00: $5,000.00 of it the organizations', $250.00 ours.
      def check_row(difference: 0)
        PlatformReconciliation.create!(checked_at: Time.current, checked_on: Date.current, stripe_balance_cents: 525_000, held_for_orgs_cents: 500_000,
                                       cocoscout_cents: 25_000, imported_net_cents: 525_000, difference_cents: difference,
                                       details: { "stripe_available_cents" => 525_000 })
      end

      before do
        last_month = Date.current.prev_month.beginning_of_month
        CocoScoutLedgerEntry.create!(entry_type: "ticket_fee", amount_cents: 38_600, occurred_at: last_month + 14.days, organization: organization)
        CocoScoutLedgerEntry.create!(entry_type: "stripe_fee", amount_cents: -13_600, occurred_at: last_month.end_of_month.in_time_zone.change(hour: 12),
                                     description: "Connect (#{last_month.iso8601} - #{last_month.end_of_month.iso8601}): Active Account Billing")
        allow(StripeBalanceImport).to receive(:run!)
      end

      it "offers what's ours, less what Stripe takes as the month ends" do
        check_row
        get finances_path
        expect(response.body).to include("Withdraw to our bank", "$114.00</span> can safely leave Stripe", "Stripe&#39;s own fees still to come",
                                         "$136.00", 'value="114.00"')
        # The bank's side isn't known, and that never stops a withdrawal.
        expect(response.body).to include("Not known", "isn't known until you enter the bank&#39;s balance")
      end

      it "says how much of what's in Stripe is CocoScout's own, and what that is made of" do
        check_row
        get finances_path
        own = Nokogiri::HTML(response.body).at_css("[data-own-money]").text.squish
        expect(own).to include("CocoScout's own money in Stripe $250.00", "of $5,250.00 in Stripe", "Ours: $250.00 (5%)", "The organizations': $5,000.00 (95%)")
        expect(own).to include("What ours is made of", "Free to withdraw today", "$114.00", "Kept for Stripe's own fees", "$136.00", "Ours in Stripe $250.00")
        expect(own).to include("Everything that is CocoScout's, wherever it is", "In our bank Not entered", "Owed to us $0.00", "CocoScout has $250.00", "Without what's in the bank")

        CompanyBank.save!(balance_cents: 193_000, least_cents: 0, through_on: nil)
        get finances_path
        own = Nokogiri::HTML(response.body).at_css("[data-own-money]").text.squish
        expect(own).to include("In our bank $1,930.00 Entered today", "CocoScout has $2,180.00")
        expect(own).not_to include("Without what's in the bank")
      end

      it "sends our own money, and never the organizations'" do
        allow(PlatformReconciliationCheck).to receive(:run!).and_return(check_row)
        expect(Stripe::Payout).to receive(:create).once.with(hash_including(amount: 11_400, currency: "usd"), hash_including(:idempotency_key))
                                                  .and_return(Stripe::Payout.construct_from(id: "po_1", arrival_date: Time.utc(2026, 12, 15).to_i))
        post finances_withdraw_path, params: { amount: "300" }
        expect(flash[:alert]).to include("Withdraw between $1 and $114.00")

        expect { post finances_withdraw_path, params: { amount: "$114.00" } }.to have_enqueued_job(PlatformCheckNowJob)
        expect(flash[:notice]).to include("Withdrawing $114.00 to CocoScout's bank", "about Dec 15")
      end

      it "sends nothing while our records and Stripe disagree" do
        allow(PlatformReconciliationCheck).to receive(:run!).and_return(check_row(difference: 1_200))
        expect(Stripe::Payout).not_to receive(:create)
        post finances_withdraw_path, params: { amount: "50" }
        expect(response).to redirect_to(finances_stripe_check_path)
        expect(flash[:alert]).to include("Nothing was withdrawn")
      end

      it "sends nothing when nothing is ours" do
        CocoScoutLedgerEntry.create!(entry_type: "payout_to_bank", amount_cents: -25_000, occurred_at: Time.current)
        allow(PlatformReconciliationCheck).to receive(:run!).and_return(check_row)
        expect(Stripe::Payout).not_to receive(:create)
        post finances_withdraw_path, params: { amount: "50" }
        expect(flash[:alert]).to include("Nothing can leave Stripe right now")
      end
    end

    describe "what the bank needs" do
      let!(:december) do
        [ 13_000, 13_500 ].each_with_index.map do |cents, index|
          CompanyExpense.create!(vendor: "Amazon", bill_total_cents: cents, period_month: Date.new(2026, 11 + index, 1), billed_on: Date.new(2026, 11 + index, 1), confirmed_at: Time.current)
        end.last
      end

      before do
        travel_to Time.zone.local(2026, 12, 16, 10)
        PlatformReconciliation.create!(checked_at: Time.current, checked_on: Date.current, stripe_balance_cents: 525_000, held_for_orgs_cents: 500_000,
                                       cocoscout_cents: 25_000, imported_net_cents: 525_000, difference_cents: 0, details: { "stripe_available_cents" => 525_000, "settling" => [] })
        CocoScoutLedgerEntry.create!(entry_type: "ticket_fee", amount_cents: 25_000, occurred_at: Time.current, organization: organization)
      end

      after { travel_back }

      def number(name) = Nokogiri::HTML(response.body).at_css("[data-number='#{name}']").text

      it "marks a withdrawal on its way as already in the bank's balance, and puts it back" do
        patch finances_bank_path, params: { balance: "$40.00", least: "0", through: "2027-01-11" }
        line = StripeBalanceTransaction.create!(stripe_id: "txn_a", txn_type: "payout", reporting_category: "payout", amount_cents: -3_000, net_cents: -3_000,
                                                occurred_at: Time.current, status: "available", category: "payout_to_bank", match_status: "matched")
        get finances_path
        expect(response.body).to include("A withdrawal already made reaches the bank", "It has already arrived")

        post finances_bank_arrived_path(line)
        expect(flash[:notice]).to eq("$30.00 is counted as already in the bank's balance.")
        get finances_path
        expect(response.body).not_to include("A withdrawal already made reaches the bank")
        expect(response.body).to include("you said it is already in the bank", "Count it as on its way")

        delete finances_bank_arrived_path(line)
        get finances_path
        expect(response.body).to include("A withdrawal already made reaches the bank")
      end

      it "shows both numbers, the recommendation, and the shortfall, from what's typed in" do
        patch finances_bank_path, params: { balance: "$40.00", least: "0", through: "2027-01-11" }
        get finances_path
        expect([ number("can-move"), number("must-move") ]).to eq([ "$250.00", "$95.00" ])
        expect(response.body).to include("Withdraw $95.00 by Tuesday, December 29", "That covers every bill through January 11", "Expected, from December&#39;s bill, which came December 1",
                                         "Nothing is expected to leave the bank before January 1", "Amazon takes its payment", "$0.00 left in the bank")

        patch finances_bank_path, params: { balance: "0", least: "200", through: "2027-01-11" }
        get finances_path
        expect([ number("can-move"), number("must-move") ]).to eq([ "$250.00", "$335.00" ])
        expect(response.body).to include("Withdraw $250.00 by Tuesday, December 29", "all that can safely leave Stripe today", "The bank needs $335.00",
                                         "The bank goes down to $115.00 on January 1, under the $200.00 you keep there", "Withdraw to our bank", 'value="250.00"')
      end

      it "saves nothing it can't read, and clears what's blank" do
        patch finances_bank_path, params: { balance: "about 40", least: "0" }
        expect(flash[:alert]).to include("wasn't saved")
        expect(CompanyBank.current.balance_cents).to be_nil

        patch finances_bank_path, params: { balance: "40", least: "0", through: "" }
        expect(CompanyBank.current).to have_attributes(balance_cents: 4_000, least_cents: 0, entered_on: Date.new(2026, 12, 16), through_on: nil)
        patch finances_bank_path, params: { balance: "", least: "" }
        expect(CompanyBank.current).to have_attributes(balance_cents: nil, least_cents: nil, entered_on: nil)
      end

      it "never dates an old balance today when only the least to keep changes" do
        patch finances_bank_path, params: { balance: "40", least: "0" }
        travel_to Time.zone.local(2026, 12, 28, 10)
        get finances_path
        expect(response.body).to include("more than a week ago", "Leave it blank to keep $40.00 from December 16")
        patch finances_bank_path, params: { balance: "", least: "50" }
        expect(CompanyBank.current).to have_attributes(balance_cents: 4_000, entered_on: Date.new(2026, 12, 16), least_cents: 5_000)
        # The same amount, entered again, is today's.
        patch finances_bank_path, params: { balance: "40", least: "50" }
        expect(CompanyBank.current.entered_on).to eq(Date.new(2026, 12, 28))
      end

      it "corrects, removes, and puts back an expected bill, and adds one by hand" do
        ids = { expected_from_id: december.id, expected_on: "2027-01-01" }
        patch finances_bank_path, params: { balance: "0", least: "0", through: "2027-01-11" }
        post finances_bank_bills_path, params: ids.merge(vendor: "Amazon", amount: "150.00", due_on: "2027-01-03")
        get finances_path
        expect(number("must-move")).to eq("$150.00")

        delete finances_bank_bills_path, params: { id: CompanyUpcomingBill.sole.id }
        get finances_path
        expect(number("must-move")).to eq("$0.00")
        expect(response.body).to include("you removed it", "Put it back")

        delete finances_bank_bill_undo_path(CompanyUpcomingBill.sole)
        post finances_bank_bills_path, params: { vendor: "Mailgun", amount: "18.00", due_on: "2027-01-07" }
        get finances_path
        expect(number("must-move")).to eq("$153.00")

        post finances_bank_bills_path, params: { vendor: "Mailgun", amount: "lots", due_on: "2027-01-07" }
        expect(flash[:alert]).to include("wasn't saved")
        # None of it counts as a cost.
        expect(CompanyExpense.count).to eq(2)
      end
    end

    it "steers a refund to a credit, unless the organization has no bills coming" do
      allow(UsageRules).to receive(:staff).and_return({})
      allow(UsageRules).to receive(:performers).and_return(organization.id => (1..53).index_with { Time.current })
      month = { period_start: Time.zone.local(2026, 10, 1), period_end: Time.zone.local(2026, 11, 1), paid_at: Time.current }
      %w[3 4].each do |n|
        BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_#{n}", number: "SG-000#{n}", kind: "usage", status: "paid",
                               amount_due_cents: 15_900, amount_paid_cents: 15_900, **month)
      end
      organization.update!(subscription_status: "active", stripe_customer_id: "cus_sg", comped_usage: false)
      get finances_path
      expect(response.body).to include("A credit is better here", "They still get every dollar back", "Credit next bill instead", "Refund anyway")

      organization.update!(subscription_status: "canceled")
      get finances_path
      expect(response.body).to include("A refund is the way to give this back", "has no bills coming from us")
      expect(response.body).not_to include("Credit next bill instead")
    end

    it "shows one month's money in full when its row opens" do
      CocoScoutLedgerEntry.create!(entry_type: "ticket_fee", amount_cents: 14_350, occurred_at: Time.zone.local(2026, 10, 15), organization: organization)
      CocoScoutLedgerEntry.create!(entry_type: "stripe_fee", amount_cents: -13_000, occurred_at: Time.zone.local(2026, 10, 31, 12),
                                   description: "Connect (2026-10-01 - 2026-10-31): Active Account Billing")
      get finances_month_path(month: "2026-10")
      expect(response.body).to include("month-detail-2026-10", "Where it came from and where it went", "50¢ ticket fees (287 tickets)", "$143.50",
                                       "Stripe: Connect: Active Account Billing", "less $130.00", "Who paid us in October")
      get finances_month_path(month: "2026-13")
      expect(response).to have_http_status(:not_found)
      # An old link to the CocoScout tab with a period opens Profit.
      get finances_path(period: "2026-10")
      expect(response).to redirect_to(finances_profit_path(period: "2026-10"))
      get finances_profit_path(period: "2026-10")
      expect(response.body).to include("October 2026", "50¢ ticket fees (287 tickets)", finances_profit_path(period: "last_month"))
    end

    it "lists each organization's money, and one organization's in full" do
      create(:course_registration, course_offering: course_offering, amount_cents: 10_000, status: "confirmed", stripe_payment_intent_id: "pi_c", cocoscout_fee_cents: 1_000)
      batch = organization.payout_batches.create!(kind: "payout", status: "funding", trigger: "manual", total_cents: 200_000, funding_status: "processing")
      get finances_organizations_path
      expect(response.body).to include(organization.name, "Moving now")

      get finances_org_detail_path(org_id: organization.id)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("We hold for them", "Payout run ##{batch.id}: bank debit on its way in", "$2,000.00", "Every movement of their balance",
                                       "Course payments recorded by hand")
      get finances_org_courses_path(org_id: organization.id)
      expect(response.body).to include("Course Breakdown")
    end

    it "lists an organization on Pro through the monthly bill before any money has moved for it" do
      on_bill = create(:organization, name: "On The Bill Players")
      on_bill.update!(pro_monthly_from: 1.day.ago)
      ended = create(:organization, name: "Ended Pro Players")
      ended.update!(pro_monthly_from: 2.months.ago, pro_monthly_until: 1.month.ago)
      get finances_organizations_path
      expect(response.body).to include("On The Bill Players")
      expect(response.body).not_to include("Ended Pro Players")
    end

    it "says a part-month Pro on the next bill is Pro, not usage" do
      travel_to Time.zone.local(2026, 11, 14, 12) do
        organization.update!(pro_monthly_from: Time.zone.local(2026, 11, 13, 9))
        get finances_org_detail_path(org_id: organization.id)
        expect(response.body).to include("0 staff members and 0 others paid",
                                         "Next month's bill so far: $17.40, Pro $17.40 for part of the month and usage $0.00")
        expect(response.body).not_to include("next month's usage bill")
      end
    end

    it "shows plans, comps and bills" do
      organization.update!(comped_indefinitely: true, comped_usage: false, stripe_customer_id: "cus_1")
      BillingInvoice.create!(organization: organization, stripe_invoice_id: "in_1", kind: "usage", status: "open", amount_due_cents: 3_500,
                             amount_remaining_cents: 3_500, failed_at: Time.current, period_start: 1.month.ago)
      get finances_subscriptions_path
      expect(response.body).to include("Plan comped · usage billed", "Usage, $35.00: payment failed", "Bills that failed")
    end

    it "shows the Stripe check, and lets a line be explained" do
      line = StripeBalanceTransaction.create!(stripe_id: "txn_1", txn_type: "adjustment", reporting_category: "other_adjustment", amount_cents: 500,
                                              net_cents: 500, occurred_at: Time.current)
      allow(Stripe::Balance).to receive(:retrieve).and_return(Stripe::Balance.construct_from(available: [ { amount: 500, currency: "usd" } ], pending: []))
      PlatformReconciliationCheck.run!

      get finances_stripe_check_path
      expect(response.body).to include("Stripe lines that need a look (1)", "Not recognized", "Record $5.00 as the opening difference")

      post finances_explain_line_path(line), params: { note: "Stripe test credit" }
      expect(line.reload.match_status).to eq("explained")
      expect(PlatformReconciliation.latest).to be_clean
    end

    it "names the record a mismatched line belongs to" do
      registration = create(:course_registration, course_offering: course_offering, amount_cents: 7_000, status: "confirmed", stripe_payment_intent_id: "pi_m")
      StripeBalanceTransaction.create!(stripe_id: "txn_m", txn_type: "charge", reporting_category: "charge", amount_cents: 7_500, net_cents: 7_500,
                                       occurred_at: Time.current, category: "course_registration", match_status: "mismatch",
                                       matched: registration, expected_cents: 7_000)
      get finances_stripe_check_path
      expect(response.body).to include("Course registration ##{registration.id}: amount disagrees (ours $70.00)")
    end

    it "redirects non-superadmins" do
      sign_in_as_regular
      [ finances_path, finances_profit_path, finances_projections_path ].each do |path|
        get path
        expect(response).to redirect_to(my_dashboard_path)
      end
    end

    it "lists Profit and Projections right after CocoScout, and keeps the CPA's download where the apps open it" do
      get finances_profit_path
      tabs = response.body[response.body.index("flex gap-6 overflow-x-auto")..]
      expect(%w[CocoScout Profit Projections Costs].map { |tab| tabs.index(">#{tab}<") }).to eq(%w[CocoScout Profit Projections Costs].map { |tab| tabs.index(">#{tab}<") }.sort)
      expect(response.body).to include("Month by month", "Download for the CPA", finances_path(period: "this_month", format: :csv))
    end

    describe "Projections" do
      around { |example| travel_to(Time.zone.local(2026, 12, 12, 12)) { example.run } }

      let(:theater) { create(:organization, name: "Stars & Garters") }

      before do
        { 8 => 22_180, 9 => 18_500, 10 => 54_506 }.each do |month, cents|
          CocoScoutLedgerEntry.create!(entry_type: "subscription", amount_cents: cents, occurred_at: Time.zone.local(2026, month, 15))
        end
        CocoScoutLedgerEntry.create!(entry_type: "ticket_fee", amount_cents: 19_450, occurred_at: Time.zone.local(2026, 11, 15), organization: theater)
        CocoScoutLedgerEntry.create!(entry_type: "ticket_processing", amount_cents: 30_792, occurred_at: Time.zone.local(2026, 11, 15), organization: theater)
        CocoScoutLedgerEntry.create!(entry_type: "subscription", amount_cents: 2_900, occurred_at: Time.zone.local(2026, 11, 15), organization: theater)
        CocoScoutLedgerEntry.create!(entry_type: "processing_cost", amount_cents: -30_609, occurred_at: Time.zone.local(2026, 11, 15),
                                     source_type: "TicketOrder", source_id: 1)
        CompanyExpense.create!(vendor: "Amazon", category: "hosting", bill_total_cents: 13_513, period_month: Date.new(2026, 11, 1), confirmed_at: Time.current,
                               breakdown: [ [ "Savings Plans for AWS Compute usage", 5_009 ], [ "Amazon Elastic Compute Cloud", 552 ], [ "Elastic Load Balancing", 1_892 ] ])
        CompanyExpense.create!(vendor: "Anthropic", category: "development", bill_total_cents: 11_500, period_month: Date.new(2026, 11, 1), confirmed_at: Time.current)
      end

      it "starts from last month as Month by month ended it, in words" do
        get finances_projections_path
        expect(response).to have_http_status(:ok)
        body = CGI.unescapeHTML(response.body)
        # November: $531.42 earned, $306.09 to Stripe, $250.13 building and running: lost $24.80.
        expect(body).to include("Every projection starts from November 2026, the last full month: we earned $531.42,",
                                "Stripe took $306.09 of it, building and running cost $250.13, and we lost $24.80.",
                                "December is projected too, since it isn't over yet.")
        # August to October earned $951.86 with nothing spent, so we're ahead.
        expect(body).to include("Since we started, we've made $927.06.", "Since we started carries on from the $927.06 we've made so far.")
        expect(body).to include("November's bills were Amazon $135.13 and Anthropic $115.00.")
        expect(body).not_to include("theater")
      end

      it "counts new Pro members from Pro's price and the tickets sold last month" do
        get finances_projections_path
        body = CGI.unescapeHTML(response.body)
        expect(body).to include("New Pro members per month", "Tickets each one sells per month, on average",
                                "In November, 389 tickets were sold by one organization (Stars & Garters).",
                                "Pro is $29.00 per month, or $299.00 per year, which is $24.92 per month.",
                                "buyers also paid us $0.79 per ticket in card processing, and Stripe charged us $0.78 per ticket for it")
        servers = CocoScoutProjection.new.servers
        expect(body).to include("Amazon's November 2026 bill spent $55.61 on compute for our #{servers} servers")
      end

      it "hands the page every number it projects from, and draws the chart from Month by month" do
        get finances_projections_path
        config = JSON.parse(CGI.unescapeHTML(response.body[/data-finance-projection-config-value="([^"]*)"/, 1]))
        expect(config).to include("first_month" => "2026-12-01")
        expect(config["base"]).to include("earned" => 53_142, "stripe" => 30_609, "fixed" => 25_013)
        expect(config["windows"]["3"]).to include("dollars_cents" => ((53_142 - 22_180) / 3.0).round, "from" => "2026-09-01", "to" => "2026-11-01")
        expect(config["windows"]["6"]["percent"]).to be_nil
        expect(config["defaults"]).to include("mode" => "lately", "window" => 3, "members" => 0, "tickets" => 389, "pro" => 2_900, "fee" => 50,
                                              "share" => (30_609 * 100.0 / 53_142).round(2), "horizon" => 12)
        expect(config["history"].last).to eq("month" => "2026-11-01", "earned" => 53_142, "kept" => 53_142 - 30_609 - 25_013)
        expect(response.body).to include('data-controller="line-chart"', 'data-line-chart-unit-value="month"', 'data-line-chart-projected-from-value="2026-12-01"')
      end
    end
  end

  describe "GET /superadmin/finances/courses/:course_offering_id" do
    before { sign_in_as_superadmin }

    it "shows course detail page with revenue summary" do
      create(:course_registration, course_offering: course_offering, amount_cents: 10000, status: "confirmed")
      get finances_course_detail_path(course_offering_id: course_offering.id)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(course_offering.title)
      expect(response.body).to include("Revenue Summary")
      expect(response.body).to include("Record Payment")
    end

    it "shows fully paid message when balance is zero" do
      create(:course_registration, course_offering: course_offering, amount_cents: 10000, status: "confirmed")
      owed = OrgPayout.owed_cents_for_course(course_offering)
      create(:org_payout, organization: organization, course_offering: course_offering, amount_cents: owed)
      get finances_course_detail_path(course_offering_id: course_offering.id)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Fully Paid")
    end
  end

  describe "POST /superadmin/finances/courses/:course_offering_id/pay" do
    before { sign_in_as_superadmin }

    it "creates a full_course payment" do
      create(:course_registration, course_offering: course_offering, amount_cents: 10000, cocoscout_fee_cents: 1000, status: "confirmed")

      expect {
        post finances_record_payment_path(course_offering_id: course_offering.id), params: {
          payout_type: "full_course",
          payment_method: "check",
          notes: "Full course payment"
        }
      }.to change(OrgPayout, :count).by(1)

      payout = OrgPayout.last
      expect(payout.amount_cents).to eq(9000) # 10000 gross - 1000 stored CocoScout fee
      expect(payout.payout_type).to eq("full_course")
      expect(payout.payment_method).to eq("check")
      expect(payout.status).to eq("paid")
      expect(response).to redirect_to(finances_course_detail_path(course_offering_id: course_offering.id))
    end

    it "creates a custom payment" do
      expect {
        post finances_record_payment_path(course_offering_id: course_offering.id), params: {
          payout_type: "custom",
          amount: "50.00",
          payment_method: "cash",
          notes: "Partial"
        }
      }.to change(OrgPayout, :count).by(1)

      expect(OrgPayout.last.amount_cents).to eq(5000)
    end

    it "creates a per_session payment" do
      location = create(:location, organization: organization)
      show1 = create(:show, production: production, course_offering: course_offering, location: location, date_and_time: 1.day.from_now)
      show2 = create(:show, production: production, course_offering: course_offering, location: location, date_and_time: 2.days.from_now)
      create(:course_registration, course_offering: course_offering, amount_cents: 10000, cocoscout_fee_cents: 1000, status: "confirmed")

      expect {
        post finances_record_payment_path(course_offering_id: course_offering.id), params: {
          payout_type: "per_session",
          session_ids: [ show1.id ],
          payment_method: "cash"
        }
      }.to change(OrgPayout, :count).by(1)

      payout = OrgPayout.last
      expect(payout.payout_type).to eq("per_session")
      expect(payout.covers_sessions).to eq([ show1.id ])
      # 9000 owed total / 2 sessions * 1 session = 4500
      expect(payout.amount_cents).to eq(4500)
    end
  end

  describe "DELETE /superadmin/finances/payments/:id" do
    before { sign_in_as_superadmin }

    it "deletes a payment and redirects to course detail" do
      payout = create(:org_payout, organization: organization, course_offering: course_offering)

      expect {
        delete finances_delete_payment_path(id: payout.id)
      }.to change(OrgPayout, :count).by(-1)

      expect(response).to redirect_to(finances_course_detail_path(course_offering_id: course_offering.id))
    end

    it "redirects to org detail if no course_offering" do
      payout = create(:org_payout, organization: organization, course_offering: nil)

      delete finances_delete_payment_path(id: payout.id)
      expect(response).to redirect_to(finances_org_courses_path(org_id: organization.id))
    end
  end
end
