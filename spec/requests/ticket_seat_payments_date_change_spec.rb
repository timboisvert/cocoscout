# frozen_string_literal: true

require "rails_helper"

# A season paid over time (Ticketing::SeatPayments) when one of its dates is
# canceled or moved while the seats are held (ShowChangePlan::HeldSeats,
# Ticketing::SeatPayments::DateCanceled), and the notifications to the
# organization's team when a payment is missed or a plan ends unpaid.
RSpec.describe "A season paid over time, and a date that changes", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) do
    TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters", pay_over_time: true, pay_over_time_choices: %w[2 4 monthly], pay_over_time_unpaid: "refund") }
  end
  let!(:location) { create(:location, organization: org, name: "The Lodge") }
  let(:room) { location.default_room }
  let(:production) { create(:production, organization: org, name: "Winter Follies") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let!(:premium) { setup.ticket_tiers.create!(name: "Premium", price_cents: 4_000, position: 0) }
  let!(:show_one) { create(:show, production: production, location: location, date_and_time: Time.zone.parse("2027-04-14 19:00"), duration_minutes: 120) }
  let!(:show_two) { create(:show, production: production, location: location, date_and_time: Time.zone.parse("2027-04-21 19:00"), duration_minutes: 120) }
  let(:shows) { [ show_one, show_two ] }
  let(:chart) do
    chart = org.seat_charts.create!(location_space: room, name: "Concert layout")
    orchestra = chart.sections.create!(name: "Orchestra", kind: "rows", position: 0)
    orchestra.add_rows!(count: 2, per_row: 6, first_row: "A", first_number: 1)
    chart.relayout!
    chart.update!(status: "active")
    premium.zones.create!(seat_section: orchestra)
    setup.update!(seating_mode: "reserved", seat_chart: chart)
    chart
  end
  let(:orchestra) { chart.sections.first }
  let(:listings) { chart; ProductionTicketingDates.sync!(setup); shows.map { |s| TicketListing.find_by!(show: s) } }
  let(:date_tiers) { listings.map { |l| l.ticket_tiers.find_by!(source_tier_id: premium.id) } }
  let(:season) do
    org.ticket_passes.create!(name: "The 2027 Season", kind: "subscription", price_cents: 12_000, status: "on_sale",
                              pass_shows_attributes: date_tiers.map { |t| { ticket_tier_id: t.id } })
  end
  let(:intents) { [] }
  let(:refunds) { [] }
  let(:declined) { [] }
  let(:refund_fails) { [] }

  def seat(label) = orchestra.seats.find_by!(label: label)
  def account(key) = ChartOfAccounts.account(org, key).natural_balance_cents
  def money(cents) = Ticketing::SeatPayments.sentence_money(cents)
  def mail_to_maya(words) = ActionMailer::Base.deliveries.select { |m| m.to == [ "maya.ellis@example.com" ] && m.subject.include?(words) }
  def text(mail) = Nokogiri::HTML(mail.html_part&.body&.decoded || mail.body.decoded).text.squish
  def base(payment) = payment.total_cents - payment.buyer_fee_cents
  def order_on(purchase, show) = purchase.ticket_orders.find { |order| order.ticket_listing.show_id == show.id }

  before { travel_to(Time.zone.parse("2027-01-04 12:00")) }
  after { travel_back }

  before do
    TicketSeatPaymentTemplates.ensure!
    DateChangeTemplates.ensure!
    allow(Stripe::Customer).to receive(:create).and_return(Stripe::Customer.construct_from(id: "cus_maya"))
    allow(Stripe::PaymentMethod).to receive(:retrieve).and_return(Stripe::PaymentMethod.construct_from(id: "pm_visa", card: { brand: "visa", last4: "4242" }))
    allow(Stripe::PaymentMethod).to receive(:detach)
    allow(Stripe::PaymentIntent).to receive(:create) do |params, _options|
      raise Stripe::CardError.new("Your card was declined.", nil, code: "card_declined") if declined.any?

      intents << params
      Stripe::PaymentIntent.construct_from(id: "pi_#{intents.size}", client_secret: "secret_#{intents.size}", amount: params[:amount], status: "succeeded",
                                           payment_method: "pm_visa", setup_future_usage: params[:setup_future_usage],
                                           latest_charge: { id: "ch_#{intents.size}", balance_transaction: { fee: 100 } })
    end
    allow(Stripe::PaymentIntent).to receive(:retrieve) do |arg|
      id = arg.is_a?(Hash) ? arg[:id] : arg
      params = intents[id.delete("pi_").to_i - 1]
      Stripe::PaymentIntent.construct_from(id: id, amount: params[:amount], status: "succeeded", payment_method: "pm_visa", setup_future_usage: params[:setup_future_usage],
                                           latest_charge: { id: "ch_x", balance_transaction: { fee: 100 } })
    end
    allow(Stripe::Refund).to receive(:create) do |params, _options|
      raise Stripe::InvalidRequestError.new("The charge can't be refunded right now.", nil) if refund_fails.any?

      refunds << params
      Stripe::Refund.construct_from(id: "re_#{refunds.size}", amount: params[:amount])
    end
  end

  # A season's seats B 3 and B 4, held from the first of four payments.
  def held_season!(pay: "4")
    post tickets_pass_checkout_path(org: "starsandgarters", pass: season.slug), params: { seat_ids: [ seat("B 3").id, seat("B 4").id ] }
    order = TicketOrder.order(:id).last.ticket_purchase.primary_order
    get tickets_checkout_path(token: order.token, pay: pay)
    order.ticket_purchase.ticket_orders.update_all(created_at: 10.seconds.ago)
    post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Maya Ellis", buyer_email: "maya.ellis@example.com", plan_ok: "1", pay_choice: pay }, as: :json
    perform_enqueued_jobs { get tickets_checkout_done_path(token: order.token) }
    purchase = order.ticket_purchase.reload
    [ purchase, Ticketing::SeatPayments.plan_for(purchase) ]
  end

  def run_day!(date)
    travel_to(Time.zone.parse("#{date} 09:00"))
    perform_enqueued_jobs { Ticketing::SeatPayments.run!(Date.parse(date)) }
  end

  def change_for(kind, dates, **attrs)
    org.date_changes.create!(kind: kind, show: dates.first, production: production, created_by_user: owner, scope: "this", show_ids: dates.map(&:id), **attrs)
  end

  def review(change) = ShowChangePlan::Review.new(change, ShowChangePlan.new(change))

  def apply!(change)
    change.update!(status: "applying", steps: review(change).planned_steps)
    perform_enqueued_jobs { ShowChangePlan::Apply.call(change.reload, by: owner) }
    change.reload
  end

  describe "a canceled date" do
    it "comes off the payments still to be made, the last first, and the rest goes on to the tickets" do
      rate = org.tax_rates.create!(name: "City", rate_bps: 1_000)
      org.tax_rules.create!(money_kind: "tickets", mode: "added", tax_rate_ids: [ rate.id ])
      purchase, plan = held_season!
      before_payments = plan.payments.map { |payment| [ base(payment), payment.platform_fee_cents ] }
      first = plan.payments.first
      dropped = order_on(purchase, show_two)
      kept = order_on(purchase, show_one)
      share = dropped.total_cents - dropped.buyer_fee_cents
      expect(plan.payments.sum(&:tax_cents)).to eq(purchase.tax_cents)
      expect(dropped.tax_cents).to be_positive
      # Sales tax on the whole sale was set aside from the first payment.
      expect(account(:tax_to_remit)).to be > kept.tax_cents
      ActionMailer::Base.deliveries.clear

      change = change_for("cancel", [ show_two ])
      expect(ShowChangePlan.new(change).buyers.orders).to be_empty
      expect(review(change).sentences).to include("Release the seats 1 buyer paying over time holds, take the date off what that buyer owes, " \
                                                  "refund anything paid beyond that buyer's other dates, and email that buyer.")
      expect(review(change).messages.find { |m| m.who == "Ticket buyers" }.count).to eq(1)
      change = apply!(change)

      plan.reload
      # Half the sale is gone: the last two payments with it, and the second
      # keeps its own 50 cents and loses its share of the canceled tickets'.
      expect(plan).to have_attributes(status: "active", payments_count: 2, next_due_on: Date.new(2027, 2, 4))
      expect(plan.payments.map(&:status)).to eq(%w[paid due canceled canceled])
      second = plan.payments[1]
      expect(base(second)).to eq(before_payments[1][0])
      expect(base(first.reload) + base(second)).to eq(kept.total_cents - kept.buyer_fee_cents)
      expect(before_payments.sum(&:first) - share).to eq(base(first) + base(second))
      expect(first.platform_fee_cents + second.platform_fee_cents).to eq((2 * 50) + 50)
      expect(second.org_net_cents).to eq(second.total_cents - second.processing_cents - second.platform_fee_cents)
      expect(plan.consent["dates_canceled"].sole).to include("order_ids" => [ dropped.id ], "refunded_cents" => 0)
      expect(refunds).to be_empty

      # The seats on that date are released; the other date's stay held.
      expect(dropped.reload).to have_attributes(status: "canceled")
      expect(dropped.tickets.pluck(:status).uniq).to eq([ "void" ])
      expect(kept.reload.status).to eq("pending")
      expect(kept.tickets.pluck(:status).uniq).to eq([ "reserved" ])
      expect(purchase.reload.status).to eq("pending")

      # One email, the cancel's own, with what happened to the payments.
      mail = ActionMailer::Base.deliveries.select { |m| m.to == [ "maya.ellis@example.com" ] }.sole
      expect(mail.subject).to include("is canceled")
      expect(text(mail)).to include("Your seats for this date were held on your payments for The 2027 Season",
                                    "came off what you have left to pay.", "You have 1 payment left: #{money(second.total_cents)} on February 4, 2027.")
      expect(text(mail)).not_to include("refunded")
      step = change.step(:held)
      expect(step).to include("status" => "done")
      expect(step["detail"]).to include("1 buyer's held seats released", "came off what the buyer owes", "and the buyer emailed")
      expect(change.undo["held_order_ids"]).to eq([ dropped.id ])
      expect(change.open_problems).to be_empty

      # Books: the canceled date's sales tax isn't set aside anymore, and what's held is the first payment less the tax still owed.
      expect(account(:tax_to_remit)).to eq(kept.tax_cents)
      expect(account(:tax_to_remit)).to eq(plan.payments.select { |payment| payment.status == "paid" }.sum(&:tax_cents))
      expect(account(:payments_on_seats_held)).to eq(base(first) - first.tax_cents)
      expect(BooksReconciliation.check(org)).to be_empty

      # Bringing the date back doesn't bring the held seats back, and says so.
      back = change_for("restore", [ show_two ], restores: change)
      expect(review(back).sentences).to include("The seats that were held on payments stay released: that order doesn't come back.")

      # The last payment issues the tickets for the date that's left, and only those.
      run_day!("2027-02-04")
      expect(plan.reload.status).to eq("paid_off")
      expect(purchase.reload).to have_attributes(status: "paid", total_cents: first.reload.total_cents + second.reload.total_cents)
      expect(kept.reload.status).to eq("paid")
      expect(kept.tickets.pluck(:status).uniq).to eq([ "valid" ])
      expect(dropped.reload.status).to eq("canceled")
      expect(account(:payments_on_seats_held)).to eq(0)
      expect(account(:tax_to_remit)).to eq(kept.tax_cents)
      expect(account(:cocoscout_balance)).to eq(first.org_net_cents + second.org_net_cents)
      expect(BooksReconciliation.check(org)).to be_empty
    end

    context "when more was paid than the other dates cost" do
      let!(:show_three) { create(:show, production: production, location: location, date_and_time: Time.zone.parse("2027-04-28 19:00"), duration_minutes: 120) }
      let(:shows) { [ show_one, show_two, show_three ] }

      it "cancels the payment left, refunds the difference out of the newest charge, and issues the other dates' tickets" do
        purchase, plan = held_season!
        run_day!("2027-02-04")
        run_day!("2027-03-04")
        plan.reload
        expect(plan.payments.map(&:status)).to eq(%w[paid paid paid due])
        third = plan.payments[2]
        dropped = order_on(purchase, show_three)
        share = dropped.total_cents - dropped.buyer_fee_cents
        over = share - base(plan.payments[3])
        expect(over).to be_between(1, base(third) - 1)
        expected_refund = (third.total_cents * Rational(over, base(third))).round
        waived = (third.platform_fee_cents * Rational(over, base(third))).round
        third_before = third.attributes.slice("total_cents", "platform_fee_cents", "processing_cents", "org_net_cents")
        ActionMailer::Base.deliveries.clear

        change = apply!(change_for("cancel", [ show_three ]))

        plan.reload
        third.reload
        expect(refunds.sole).to include(payment_intent: third.stripe_payment_intent_id, amount: expected_refund)
        expect(plan).to have_attributes(status: "paid_off", payments_count: 3, next_due_on: nil)
        expect(plan.payments.map(&:status)).to eq(%w[paid paid paid canceled])
        # The third payment is a smaller payment now; card processing on what went back stays the organization's cost.
        expect(third).to have_attributes(total_cents: third_before["total_cents"] - expected_refund, platform_fee_cents: third_before["platform_fee_cents"] - waived,
                                         processing_cents: third_before["processing_cents"], org_net_cents: third_before["org_net_cents"] - (expected_refund - waived))
        expect(OrgCashEntry.find_by(source: third, entry_type: "seat_payment_refund").amount_cents).to eq(-(expected_refund - waived))
        expect(CocoScoutLedgerEntry.where(source: third, entry_type: "ticket_processing").sum(:amount_cents)).to eq(third.processing_cents)
        expect(CocoScoutLedgerEntry.where(source: third, entry_type: "ticket_fee").sum(:amount_cents)).to eq(third.platform_fee_cents)

        paid = plan.payments.select { |payment| payment.status == "paid" }
        expect(purchase.reload).to have_attributes(status: "paid", total_cents: paid.sum(&:total_cents), org_net_cents: paid.sum(&:org_net_cents))
        expect(dropped.reload.status).to eq("canceled")
        expect(dropped.tickets.pluck(:status).uniq).to eq([ "void" ])
        [ show_one, show_two ].each do |show|
          order = order_on(purchase, show)
          expect(order.status).to eq("paid")
          expect(order.tickets.pluck(:status).uniq).to eq([ "valid" ])
        end

        # One email about the canceled date; the tickets come in their own, and nothing says "paid off" twice.
        mail = mail_to_maya("is canceled").sole
        expect(text(mail)).to include("came off what you had left to pay, and nothing is left to pay.", "#{money(expected_refund)} is on its way back to your card.",
                                      "Your tickets for your other dates are on their way in another email.")
        expect(mail_to_maya("is paid off")).to be_empty
        expect(change.step(:held)["detail"]).to include("#{money(expected_refund)} was refunded")

        expect(account(:payments_on_seats_held)).to eq(0)
        expect(account(:advance_ticket_sales)).to eq(16_000)
        expect(account(:cocoscout_balance)).to eq(paid.sum(&:org_net_cents))
        expect(account(:cocoscout_balance)).to eq(OrgCashEntry.where(organization: org).sum(:amount_cents))
        expect(BooksReconciliation.check(org)).to be_empty

        # A refund of a date later still comes out of the payments, and never more than a payment holds.
        refunds.clear
        TicketOrderRefund.issue!(order_on(purchase, show_one), by: owner, notify: false, outside_policy: true)
        expect(refunds.sum { |r| r[:amount] }).to be_positive
        expect(BooksReconciliation.check(org)).to be_empty
      end

      it "records a refund that doesn't go through as a problem, changes nothing, and Try again finishes it" do
        purchase, plan = held_season!
        run_day!("2027-02-04")
        run_day!("2027-03-04")
        dropped = order_on(purchase, show_three)
        refund_fails << true
        ActionMailer::Base.deliveries.clear

        change = apply!(change_for("cancel", [ show_three ]))
        expect(change.step(:held)).to include("status" => "problem")
        problem = change.open_problems.sole
        expect(problem).to include("kind" => "held", "order_id" => dropped.id,
                                   "label" => "Maya Ellis's held seats couldn't be released, and Maya Ellis's payments weren't changed.")
        expect(problem["detail"]).to include("The card processor couldn't refund it, so nothing was changed")
        expect(dropped.reload.status).to eq("pending")
        expect(plan.reload.payments.map(&:status)).to eq(%w[paid paid paid due])
        expect(mail_to_maya("is canceled")).to be_empty
        expect(BooksReconciliation.check(org)).to be_empty

        refund_fails.clear
        post handle_signin_path, params: { email_address: owner.email_address, password: password }
        get manage_date_change_path(change)
        expect(response.body).to include("Try again", "Mark as dealt with")
        perform_enqueued_jobs { post manage_retry_date_change_problem_path(change, problem["key"]) }
        expect(flash[:notice]).to eq("Maya Ellis's held seats are released, and Maya Ellis is emailed.")
        expect(change.reload.open_problems).to be_empty
        expect(dropped.reload.status).to eq("canceled")
        expect(plan.reload.status).to eq("paid_off")
        expect(mail_to_maya("is canceled").size).to eq(1)
        expect(BooksReconciliation.check(org)).to be_empty
      end
    end

    it "refunds everything and ends the plan when every date it held is canceled" do
      purchase, plan = held_season!
      run_day!("2027-02-04")
      plan.reload
      paid = plan.payments.first(2)
      ActionMailer::Base.deliveries.clear

      change = change_for("cancel", [ show_one, show_two ])
      expect(review(change).sentences).to include(a_string_including("take those dates off what that buyer owes"))
      change = apply!(change)

      plan.reload
      expect(plan).to have_attributes(status: "stopped", next_due_on: nil, stopped_by_id: owner.id)
      expect(plan.payments.map(&:status)).to eq(%w[refunded refunded canceled canceled])
      # Everything the buyer paid, card processing included.
      expect(refunds.map { |r| r[:amount] }).to match_array(paid.map(&:total_cents))
      expect(purchase.reload.status).to eq("canceled")
      expect(purchase.ticket_orders.map(&:status).uniq).to eq([ "canceled" ])
      expect(Ticket.where(ticket_order: purchase.ticket_orders).pluck(:status).uniq).to eq([ "void" ])
      expect(purchase.ticket_subscriptions.sole.status).to eq("canceled")
      expect(plan.patron.reload.card_payment_method_id).to be_nil

      mail = ActionMailer::Base.deliveries.select { |m| m.to == [ "maya.ellis@example.com" ] }.sole
      expect(text(mail)).to include("Your seats for these dates were held on your payments for The 2027 Season, so your payments have ended and you won't be charged again.",
                                    "Everything you paid, #{money(paid.sum(&:total_cents))}, is on its way back to your card.")
      expect(change.step(:held)["detail"]).to include("1 buyer's held seats released", "#{money(paid.sum(&:total_cents))} was refunded")

      # Books: nothing held, no tax owed, our 50 cents given back, and card processing the organization's cost.
      expect(account(:payments_on_seats_held)).to eq(0)
      expect(account(:tax_to_remit)).to eq(0)
      expect(account(:cocoscout_balance)).to eq(-paid.sum(&:processing_cents))
      expect(account(:ticketing_fees)).to eq(paid.sum(&:processing_cents))
      expect(BooksReconciliation.check(org)).to be_empty
      # Nothing is charged after.
      expect { run_day!("2027-03-04") }.not_to(change { intents.size })
    end
  end

  describe "the manager's pages" do
    before do
      held_season!
      post handle_signin_path, params: { email_address: owner.email_address, password: password }
    end

    it "lists the held seats when canceling, and says they stay released" do
      post manage_create_date_change_path(production, show_two), params: { kind: "cancel" }
      change = DateChange.last
      patch manage_date_change_dates_path(change), params: { scope: "one", commit: "continue" }
      get manage_date_change_touches_path(change)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Seats held on payments", "1 buyer paying over time holds 2 seats", "data-held-seats", "Maya Ellis", "The 2027 Season",
                                       "Release the seats and email the buyer")
      get manage_date_change_review_path(change)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Release the seats 1 buyer paying over time holds",
                                       "Refunds and messages", "be taken back once they go, and seats held on payments stay released.")
    end

    it "counts the held seats' buyer when moving" do
      post manage_create_date_change_path(production, show_two), params: { kind: "move" }
      change = DateChange.last
      change.update!(move: { "date" => "2027-04-23", "starts" => "19:00", "ends" => "21:00" }, show_ids: [ show_two.id ])
      get manage_date_change_touches_path(change)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Ticket buyers", "1 buyer paying over time holds 2 seats", "Seats held on payments stay held, and the payments don&#39;t change.")
      get manage_date_change_review_path(change)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Email 1 buyer paying over time the new date and time.", "Buyers paying over time")
    end
  end

  describe "a moved date" do
    it "keeps the seats held and emails the buyer in words true for held seats" do
      purchase, plan = held_season!
      order = order_on(purchase, show_two)
      ActionMailer::Base.deliveries.clear

      change = change_for("move", [ show_two ], move: { "date" => "2027-04-23", "starts" => "19:00", "ends" => "21:00" })
      expect(review(change).sentences).to include("Email 1 buyer paying over time the new date and time. The seats stay held, and the payments don't change.")
      expect(review(change).messages.find { |m| m.who == "Buyers paying over time" }).to have_attributes(count: 1)
      expect(review(change).warnings).to be_empty
      change = apply!(change)

      expect(show_two.reload.date_and_time.to_date).to eq(Date.new(2027, 4, 23))
      mail = ActionMailer::Base.deliveries.select { |m| m.to == [ "maya.ellis@example.com" ] }.sole
      expect(mail.subject).to include("has a new date")
      expect(text(mail)).to include("Your seats were held for Wednesday, April 21 at 7:00 PM", "They're now held for Friday, April 23 at 7:00 PM",
                                    "Your seats stay held, and your payments don't change.")
      expect(text(mail)).not_to include("Your tickets work as they are", "Pay the rest now")
      expect(change.step(:buyers)["detail"]).to eq("1 buyer emailed")
      expect(change.open_problems).to be_empty
      expect(order.reload).to have_attributes(status: "pending", told_starts_at: show_two.date_and_time)
      expect(plan.reload).to have_attributes(status: "active", last_due_on: Date.new(2027, 4, 7))
      expect(plan.payments.map(&:status)).to eq(%w[paid due due due])
      expect(TicketShowChange.changed_orders).to be_empty
    end

    it "warns the manager and the buyer when the last payment isn't before the new date" do
      purchase, = held_season!
      ActionMailer::Base.deliveries.clear
      change = change_for("move", [ show_one ], move: { "date" => "2027-03-20", "starts" => "19:00", "ends" => "21:00" })
      warning = "Maya Ellis's last payment for The 2027 Season is due April 4, 2027, which isn't before the new date, and the tickets arrive with that payment."
      expect(review(change).warnings).to include("#{warning} Maya Ellis is emailed how to pay the rest sooner.")
      change = apply!(change)

      mail = ActionMailer::Base.deliveries.select { |m| m.to == [ "maya.ellis@example.com" ] }.sole
      expect(text(mail)).to include("Your tickets arrive with your last payment, on April 4, 2027, which isn't before the new date.",
                                    "open your account and choose Pay the rest now", "/tickets/starsandgarters/account")
      expect(change.open_problems.sole).to include("kind" => "held_late", "label" => warning, "order_id" => order_on(purchase, show_one).id)
    end
  end

  describe "notifying the organization's team" do
    let(:box_office) { create(:user) }
    let(:marketing) { create(:user) }
    let!(:box_office_role) { create(:organization_role, user: box_office, organization: org, module_grants: { "ticketing" => "manage" }) }
    let!(:marketing_role) { create(:organization_role, user: marketing, organization: org, module_grants: { "mailing_lists" => "manage" }) }

    def notices(user, kind) = user.notifications.where(kind: kind)

    it "notifies once when a payment's third try fails, never per try, and never by email" do
      _purchase, plan = held_season!
      ActionMailer::Base.deliveries.clear
      declined << true
      run_day!("2027-02-04")
      run_day!("2027-02-07")
      expect(Notification.where(kind: "ticket_seat_payment_missed_team")).to be_empty
      run_day!("2027-02-11")
      second = plan.reload.payments[1]
      expect(second).to have_attributes(status: "failed", tries: 3)

      [ owner, box_office ].each do |user|
        notice = notices(user, "ticket_seat_payment_missed_team").sole
        expect(notice).to have_attributes(title: "Maya Ellis missed a payment for The 2027 Season", path: "/manage/ticketing/plans", category: "ticketing_money", organization: org)
      end
      expect(notices(marketing, "ticket_seat_payment_missed_team")).to be_empty
      run_day!("2027-02-20")
      expect(Notification.where(kind: "ticket_seat_payment_missed_team").count).to eq(2)
      expect(ActionMailer::Base.deliveries.flat_map(&:to).uniq).to eq([ "maya.ellis@example.com" ])
      expect(ContentTemplate.find_by(key: "ticket_seat_payment_missed_team")).to have_attributes(channel: "message")

      # Wait for the payment starts three more tries, and their last one notifies again.
      Ticketing::SeatPayments.wait!(second)
      run_day!("2027-02-21")
      run_day!("2027-02-24")
      run_day!("2027-02-28")
      expect(notices(owner, "ticket_seat_payment_missed_team").count).to eq(2)
    end

    it "notifies when a plan ends unpaid by its day, and not when a manager ends it" do
      _purchase, plan = held_season!
      declined << true
      run_day!("2027-02-04")
      run_day!("2027-04-08")
      expect(plan.reload.status).to eq("ended_unpaid")
      [ owner, box_office ].each do |user|
        expect(notices(user, "ticket_seat_payment_ended_team").sole).to have_attributes(title: "Maya Ellis's payments for The 2027 Season ended unpaid", path: "/manage/ticketing/plans")
      end
      expect(notices(marketing, "ticket_seat_payment_ended_team")).to be_empty
      words = ContentTemplateService.render("ticket_seat_payment_ended_team",
                                            { person_name: "Maya Ellis", pass_name: "The 2027 Season", last_day: "April 7, 2027", plans_url: "/manage/ticketing/plans",
                                              ended_words: Ticketing::SeatPayments.send(:ended_team_words, plan, false) })[:body].to_s
      expect(words).to include("wasn't paid off by April 7, 2027", "The seats are back on sale, and", "went back to the card: what was paid, less card processing.")
    end

    it "says nothing to the team when a manager ends the plan" do
      _purchase, plan = held_season!
      Ticketing::SeatPayments.end_unpaid!(plan, by: owner)
      expect(Notification.where(kind: "ticket_seat_payment_ended_team")).to be_empty
    end
  end
end
