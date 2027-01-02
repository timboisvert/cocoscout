# frozen_string_literal: true

require "rails_helper"

# A season or a multi-show pass paid over time (the 1.7 plan's §7,
# Ticketing::SeatPayments): the choice at checkout, the box, seats held from
# the first payment and tickets with the last, reminders, three tries, a
# plan that isn't paid off, Pay the rest now, a pass whose credits arrive
# with each payment, Plans and renewals, and Books all the way through.
RSpec.describe "A season or pass paid over time", type: :request do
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
  # The first date is 100 days out: the last payment is due 7 days before it.
  let!(:show_one) { create(:show, production: production, location: location, date_and_time: Time.zone.parse("2027-04-14 19:00")) }
  let!(:show_two) { create(:show, production: production, location: location, date_and_time: Time.zone.parse("2027-04-21 19:00")) }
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
  let(:listings) { chart; ProductionTicketingDates.sync!(setup); [ show_one, show_two ].map { |s| TicketListing.find_by!(show: s) } }
  let(:date_tiers) { listings.map { |l| l.ticket_tiers.find_by!(source_tier_id: premium.id) } }
  let(:season) do
    org.ticket_passes.create!(name: "The 2027 Season", kind: "subscription", price_cents: 12_000, status: "on_sale",
                              pass_shows_attributes: date_tiers.map { |t| { ticket_tier_id: t.id } })
  end
  let(:intents) { [] }
  let(:refunds) { [] }
  let(:declined) { [] }

  def seat(label) = orchestra.seats.find_by!(label: label)
  def account(key) = ChartOfAccounts.account(org, key).natural_balance_cents
  def money(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100.0)
  def mail_to_maya(words) = ActionMailer::Base.deliveries.select { |m| m.to == [ "maya.ellis@example.com" ] && m.subject.include?(words) }

  before { travel_to(Time.zone.parse("2027-01-04 12:00")) }
  after { travel_back }

  before do
    TicketSeatPaymentTemplates.ensure!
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
      refunds << params
      Stripe::Refund.construct_from(id: "re_#{refunds.size}", amount: params[:amount])
    end
  end

  # A season's checkout for seats B 3 and B 4, with a way to pay chosen.
  def start_season!(pay: "monthly", pass: season)
    post tickets_pass_checkout_path(org: "starsandgarters", pass: pass.slug), params: { seat_ids: [ seat("B 3").id, seat("B 4").id ] }
    order = TicketOrder.order(:id).last.ticket_purchase.primary_order
    get tickets_checkout_path(token: order.token, pay: pay) if pay
    order.ticket_purchase.ticket_orders.update_all(created_at: 10.seconds.ago)
    order
  end

  def pay!(order, extra = {})
    post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Maya Ellis", buyer_email: "maya.ellis@example.com" }.merge(extra), as: :json
    response.parsed_body
  end

  def finish!(order)
    perform_enqueued_jobs { get tickets_checkout_done_path(token: order.token) }
    Ticketing::SeatPayments.plan_for(order.ticket_purchase)
  end

  def held_season!(pay: "monthly")
    order = start_season!(pay: pay)
    pay!(order, plan_ok: "1", pay_choice: pay)
    [ order, finish!(order) ]
  end

  def run_day!(date)
    travel_to(Time.zone.parse("#{date} 09:00"))
    perform_enqueued_jobs { Ticketing::SeatPayments.run!(Date.parse(date)) }
  end

  def sign_in_to_account
    perform_enqueued_jobs { post tickets_account_code_path(org: "starsandgarters"), params: { email: "maya.ellis@example.com" } }
    code = ActionMailer::Base.deliveries.last.subject[/\d{6}/]
    post tickets_account_verify_path(org: "starsandgarters"), params: { email: "maya.ellis@example.com", code: code }
    get tickets_account_path(org: "starsandgarters")
  end

  def sign_in_as_manager
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  it "offers only what the organization and the pass allow, and only while there's time" do
    order = start_season!(pay: nil)
    get tickets_checkout_path(token: order.token)
    expect(response.body).to include("How would you like to pay?", "Pay in full", "2 payments", "4 payments")
    # Monthly would be four payments too, so it isn't offered twice.
    expect(response.body).not_to include(">Monthly<", "plan_ok")

    season.update!(pay_over_time_choices: %w[monthly])
    get tickets_checkout_path(token: order.token)
    expect(response.body).to include("Monthly")
    expect(response.body).not_to include("2 payments")

    profile.update!(pay_over_time: false)
    get tickets_checkout_path(token: order.token)
    expect(response.body).not_to include("How would you like to pay?")

    # Too close to the first date for a second payment a month out.
    profile.update!(pay_over_time: true)
    travel_to(Time.zone.parse("2027-03-20 12:00"))
    expect(Ticketing::SeatPayments.choices(order.ticket_purchase.reload.tap { |p| p.update_columns(expires_at: 10.minutes.from_now) })).to be_empty
  end

  it "shows every payment, keeps the box as proof, charges the first, and holds the seats" do
    order = start_season!(pay: "4")
    purchase = order.ticket_purchase
    total = purchase.total_cents
    get tickets_checkout_path(token: order.token)
    plan = Ticketing::SeatPayments.plan_for(purchase)
    firsts = plan.payments.map(&:total_cents)
    expect(plan).to have_attributes(status: "pending", payments_count: 4, last_due_on: Date.new(2027, 4, 7), unpaid: "refund")
    expect(plan.payments.map(&:due_on)).to eq([ Date.new(2027, 1, 4), Date.new(2027, 2, 4), Date.new(2027, 3, 4), Date.new(2027, 4, 4) ])
    # Each payment after the first adds 50 cents and its own card processing.
    expect(firsts.sum).to be > total
    expect(firsts.max - firsts.min).to be <= 1
    expect(response.body).to include("Today", "February 4, 2027", "April 4, 2027", money(firsts.sum),
                                     "with no interest. We&#39;ll remind you 3 days before each one.",
                                     "Your seats are held today, and your tickets arrive with the last payment.",
                                     "If it isn&#39;t paid off by April 7, 2027, your seats are released and what you paid is refunded, less card processing.",
                                     "I agree to these four payments on the card I pay with today.",
                                     "Pay #{money(firsts.first)} today", 'data-checkout-keep-card-value="true"')
    expect(response.body).not_to include('name="plan_ok" id="plan_ok" value="1" checked')

    # Without the box, nothing is charged.
    expect(pay!(order, pay_choice: "4")["error"]).to eq("Check the box to agree to the payments, or choose Pay in full.")
    expect(intents).to be_empty
    # A page that shows another way to pay is never charged this one.
    expect(pay!(order, plan_ok: "1", pay_choice: "full")["error"]).to include("The ways to pay changed")

    expect(pay!(order, plan_ok: "1", pay_choice: "4")).to eq("client_secret" => "secret_1")
    expect(intents.first).to include(amount: firsts.first, customer: "cus_maya", setup_future_usage: "off_session")
    plan = finish!(order)
    expect(response).to redirect_to(tickets_checkout_path(token: order.token))
    follow_redirect!
    expect(response.body).to include("Your seats are held", "Seats held", "February 4, 2027", "Open your account")

    expect(plan).to have_attributes(status: "active", email: "maya.ellis@example.com", name: "Maya Ellis")
    expect(plan.consent).to include("words" => "I agree to these four payments on the card I pay with today.", "card" => "the Visa ending 4242", "choice" => "4")
    expect(plan.consent["unpaid_words"]).to include("refunded, less card processing")
    expect(plan.payments.map(&:status)).to eq(%w[paid due due due])
    expect(plan.patron).to have_attributes(card_last4: "4242", stripe_customer_id: "cus_maya")

    # The seats are held: nobody else gets them, and no ticket is issued yet.
    purchase.reload
    expect(purchase).to have_attributes(status: "pending")
    expect(purchase.expires_at.to_date).to eq(Date.new(2027, 4, 9))
    expect(purchase.ticket_orders.map(&:status).uniq).to eq([ "pending" ])
    expect(Ticket.where(ticket_order: purchase.ticket_orders).pluck(:status).uniq).to eq([ "reserved" ])
    expect { TicketCheckout.start_pass!(pass: season, quantity: 1, seats: [ seat("B 3").id ]) }.to raise_error(TicketCheckout::Error)
    expect(purchase.ticket_subscriptions.sole.status).to eq("active")
    expect(mail_to_maya("Your payments for The 2027 Season").size).to eq(1)
    expect(mail_to_maya("Your payments for").first.html_part.body.to_s).to include("Your seats are held", "April 4, 2027", "less card processing")
    expect(ActionMailer::Base.deliveries.select { |m| m.to == [ "maya.ellis@example.com" ] }.size).to eq(1)

    # Books: the money waits in Payments on seats held, and nothing is a sale yet.
    first = plan.payments.first
    expect(account(:payments_on_seats_held)).to eq(first.total_cents - first.buyer_fee_cents - first.tax_cents)
    expect(account(:advance_ticket_sales)).to eq(0)
    expect(OrgCashEntry.where(organization: org, entry_type: "seat_payment").sum(:amount_cents)).to eq(first.org_net_cents)
    expect(BooksReconciliation.check(org)).to be_empty
    expect(TicketBalance.summary(org)).to have_attributes(upcoming_cents: first.org_net_cents, available_cents: 0)

    # The checkout is closed to changes, and coming back shows what's held.
    expect(pay!(order, plan_ok: "1")).to eq("redirect" => tickets_checkout_path(token: order.token))
    expect(intents.size).to eq(1)
  end

  it "reminds 3 days before, charges each payment on its day, and issues the tickets with the last" do
    order, plan = held_season!(pay: "4")
    purchase = order.ticket_purchase
    ActionMailer::Base.deliveries.clear

    run_day!("2027-01-31")
    expect(intents.size).to eq(1)
    run_day!("2027-02-01")
    reminder = mail_to_maya("on February 4, 2027").sole
    expect(reminder.html_part.body.to_s).to include("payment 2 of 4", "the Visa ending 4242", "If it isn&#39;t paid off by April 7, 2027", "less card processing")
    run_day!("2027-02-02")
    expect(mail_to_maya("on February 4, 2027").size).to eq(1)

    run_day!("2027-02-04")
    second = plan.reload.payments[1]
    expect(second).to have_attributes(status: "paid", stripe_payment_intent_id: "pi_2")
    expect(intents.last).to include(amount: second.total_cents, customer: "cus_maya", payment_method: "pm_visa", off_session: true, confirm: true)
    expect(mail_to_maya("Your The 2027 Season payment").size).to eq(1)
    expect(plan.next_due_on).to eq(Date.new(2027, 3, 4))
    expect(BooksReconciliation.check(org)).to be_empty
    # The same day again charges nothing twice.
    run_day!("2027-02-04")
    expect(intents.size).to eq(2)

    run_day!("2027-03-04")
    expect(Ticket.where(ticket_order: purchase.ticket_orders).pluck(:status).uniq).to eq([ "reserved" ])
    run_day!("2027-04-04")
    plan.reload
    purchase.reload
    expect(plan).to have_attributes(status: "paid_off", next_due_on: nil)
    expect(plan.payments.map(&:status).uniq).to eq([ "paid" ])
    expect(purchase).to have_attributes(status: "paid", total_cents: plan.payments.sum(&:total_cents), org_net_cents: plan.payments.sum(&:org_net_cents))
    expect(purchase.ticket_orders.map(&:status).uniq).to eq([ "paid" ])
    expect(Ticket.where(ticket_order: purchase.ticket_orders).pluck(:status).uniq).to eq([ "valid" ])
    expect(mail_to_maya("is paid off").size).to eq(1)

    # Books: nothing is held anymore, the sale is a sale, and the balance got each payment once.
    expect(account(:payments_on_seats_held)).to eq(0)
    expect(account(:advance_ticket_sales)).to eq(24_000)
    expect(account(:cocoscout_balance)).to eq(plan.payments.sum(&:org_net_cents))
    expect(OrgCashEntry.where(organization: org, entry_type: "ticket_sale")).to be_empty
    expect(BooksReconciliation.check(org)).to be_empty
    # The card was kept only for the payments.
    expect(plan.patron.reload.card_payment_method_id).to be_nil

    # A refund of one date later comes out of the payments that were made.
    one = purchase.ticket_orders.first
    refunds.clear
    TicketOrderRefund.issue!(one, by: owner, notify: false, outside_policy: true)
    expect(refunds).not_to be_empty
    expect(refunds.map { |r| r[:payment_intent] }.uniq - plan.payments.map(&:stripe_payment_intent_id)).to be_empty
    expect(plan.payments.reload.sum(&:refunded_cents)).to eq(refunds.sum { |r| r[:amount] })
    expect(BooksReconciliation.check(org)).to be_empty
  end

  it "tries a failed card three times over 7 days, then waits for the box office" do
    _order, plan = held_season!(pay: "4")
    ActionMailer::Base.deliveries.clear
    declined << true
    run_day!("2027-02-04")
    second = plan.reload.payments[1]
    expect(second).to have_attributes(status: "failed", tries: 1)
    expect(mail_to_maya("didn't go through").size).to eq(1)
    run_day!("2027-02-05")
    expect(second.reload.tries).to eq(1)
    run_day!("2027-02-07")
    run_day!("2027-02-11")
    expect(second.reload).to have_attributes(status: "failed", tries: 3)
    expect(mail_to_maya("still hasn't gone through").size).to eq(1)
    run_day!("2027-02-20")
    expect(second.reload.tries).to eq(3)
    expect(plan.reload.status).to eq("active")

    sign_in_as_manager
    get manage_ticket_programs_path
    expect(response.body).to include("Plans and renewals")
    get manage_ticket_plans_path
    expect(response.body).to include("Plans and renewals", "1 payment failed", "Maya Ellis", "maya.ellis@example.com", "The 2027 Season", "Payment 2 of 4", "tried 3 times",
                                     "Wait for the payment", "End the plan", "Open the order", "Wait for Maya Ellis&#39;s payment?", "End Maya Ellis&#39;s plan?",
                                     "go back on sale", "less card processing", "This can&#39;t be undone.")
    get manage_ticket_order_path(plan.subject.primary_order.id)
    expect(response).to have_http_status(:ok)
    get manage_patron_path(plan.patron)
    expect(response.body).to include("Payments on Maya&#39;s card", "Payment 2 of 4", "Wait for the payment", "End the plan")

    # Wait for the payment: tried again, and this time it goes through.
    perform_enqueued_jobs { post manage_ticket_plan_wait_path(plan, payment_id: second.id) }
    expect(response).to redirect_to(manage_ticket_plans_path)
    expect(second.reload).to have_attributes(status: "due", tries: 0)
    expect(mail_to_maya("We'll try your The 2027 Season payment again").size).to eq(1)
    declined.clear
    run_day!("2027-02-21")
    expect(second.reload.status).to eq("paid")
    expect(BooksReconciliation.check(org)).to be_empty
  end

  it "ends a plan that isn't paid off by the day: seats back on sale, and the money refunded less card processing" do
    order, plan = held_season!(pay: "4")
    purchase = order.ticket_purchase
    run_day!("2027-02-04")
    declined << true
    run_day!("2027-03-04")
    ActionMailer::Base.deliveries.clear
    run_day!("2027-04-07")
    expect(plan.reload.status).to eq("active")
    run_day!("2027-04-08")

    plan.reload
    paid = plan.payments.select { |payment| payment.ended_refund_cents.positive? }
    expect(plan).to have_attributes(status: "ended_unpaid")
    expect(plan.payments.map(&:status)).to eq(%w[refunded refunded canceled canceled])
    expect(refunds.map { |r| r[:amount] }).to match_array(paid.map { |payment| payment.total_cents - payment.processing_cents })
    expect(purchase.reload.status).to eq("expired")
    expect(Ticket.where(ticket_order: purchase.ticket_orders).pluck(:status).uniq).to eq([ "void" ])
    expect(purchase.ticket_subscriptions.sole.status).to eq("canceled")
    expect { TicketCheckout.start_pass!(pass: season, quantity: 1, seats: [ seat("B 3").id ]) }.not_to raise_error
    ended = mail_to_maya("have ended").sole
    expect(ended.html_part.body.to_s).to include("wasn't paid off by April 7, 2027", "Your seats were released", "less card processing")

    # Books: nothing held, nothing in the balance, no tax owed, and our 50 cents given back.
    expect(account(:payments_on_seats_held)).to eq(0)
    expect(account(:cocoscout_balance)).to eq(0)
    expect(account(:tax_to_remit)).to eq(0)
    expect(account(:ticketing_fees)).to eq(paid.sum(&:processing_cents))
    expect(BooksReconciliation.check(org)).to be_empty
    expect(TicketBalance.summary(org).total_cents).to eq(0)
  end

  it "keeps what was paid when that's the organization's setting, and a manager can end the plan early" do
    profile.update!(pay_over_time_unpaid: "keep")
    order = start_season!(pay: "2")
    get tickets_checkout_path(token: order.token)
    expect(response.body).to include("your seats are released and what you paid isn&#39;t refunded.")
    pay!(order, plan_ok: "1", pay_choice: "2")
    plan = finish!(order)
    # The setting changing later doesn't change what the buyer agreed to.
    profile.update!(pay_over_time_unpaid: "refund")
    first = plan.payments.first

    sign_in_as_manager
    declined << true
    run_day!("2027-02-04")
    get manage_ticket_plans_path
    expect(response.body).to include("isn&#39;t refunded, as Maya Ellis agreed to at checkout")
    perform_enqueued_jobs { post manage_ticket_plan_finish_path(plan) }
    expect(response).to redirect_to(manage_ticket_plans_path)
    expect(plan.reload).to have_attributes(status: "ended_unpaid", stopped_by_id: owner.id)
    expect(refunds).to be_empty
    expect(account(:payments_on_seats_held)).to eq(0)
    expect(account(:seat_payments_kept)).to eq(first.total_cents - first.buyer_fee_cents)
    expect(account(:cocoscout_balance)).to eq(first.org_net_cents)
    expect(mail_to_maya("have ended").sole.html_part.body.to_s).to include("what you paid isn&#39;t refunded")
    expect(BooksReconciliation.check(org)).to be_empty
    # The organization's money isn't held for a show anymore.
    travel_to(3.days.from_now)
    expect(TicketBalance.summary(org)).to have_attributes(upcoming_cents: 0, available_cents: first.org_net_cents)
  end

  it "shows the payments on Your account, and Pay the rest now pays it off" do
    order, plan = held_season!(pay: "4")
    purchase = order.ticket_purchase
    sign_in_to_account
    rest = Ticketing::SeatPayments.rest_line(plan)
    expect(response.body).to include("data-account-payments", "The 2027 Season", "Your seats: B 3 and B 4", "Your payments", "on the Visa ending 4242.",
                                     "Your seats are held, and your 4 tickets arrive with the last payment on April 4, 2027.",
                                     ">Paid<", ">Due<", "February 4, 2027", "We'll remind you 3 days before each payment.",
                                     "If it isn&#39;t paid off by April 7, 2027", "Change card", "Pay the rest now: ", "Pay the rest now?",
                                     "data-account-dates-held", "Seats held", "The 2027 Season, payment 1 of 4")
    expect(response.body).not_to include("data-account-season")
    # One charge for what's left costs less than three: two 50 cents and their processing aren't added.
    expect(rest.total_cents).to be < plan.payments.drop(1).sum(&:total_cents)

    # An amount the window didn't name is never charged.
    post tickets_account_pay_rest_path(org: "starsandgarters", token: plan.token), params: { amount: rest.total_cents + 1 }
    expect(flash[:alert]).to include("nothing was charged")
    expect(intents.size).to eq(1)

    perform_enqueued_jobs { post tickets_account_pay_rest_path(org: "starsandgarters", token: plan.token), params: { amount: rest.total_cents } }
    expect(flash[:notice]).to include("paid off")
    expect(intents.last).to include(amount: rest.total_cents, off_session: true)
    plan.reload
    expect(plan).to have_attributes(status: "paid_off", payments_count: 2)
    expect(plan.payments.map(&:status)).to eq(%w[paid paid canceled canceled])
    expect(purchase.reload.status).to eq("paid")
    expect(Ticket.where(ticket_order: purchase.ticket_orders).pluck(:status).uniq).to eq([ "valid" ])
    expect(account(:payments_on_seats_held)).to eq(0)
    expect(account(:advance_ticket_sales)).to eq(24_000)
    expect(BooksReconciliation.check(org)).to be_empty

    get tickets_account_path(org: "starsandgarters")
    expect(response.body).to include("data-account-season", "The 2027 Season, payment 2 of 2")
    expect(response.body).not_to include("data-account-payments")

    # Someone else's plan is nobody's to pay.
    other = Ticketing::SeatPayments.scope(org).first.dup.tap { |copy| copy.update!(token: nil, email: "jordan.ellis@example.com", status: "active") }
    post tickets_account_pay_rest_path(org: "starsandgarters", token: other.token), params: { amount: 1 }
    expect(response).to have_http_status(:not_found)
  end

  describe "a pass with credits" do
    let!(:punch_card) do
      org.ticket_passes.create!(name: "Follies Punch Card", kind: "punch_card", price_cents: 8_000, credits: 8, ends_on: Date.new(2027, 6, 30),
                                status: "on_sale", coverages_attributes: [ { production_id: production.id } ])
    end

    def start_card!(pay:)
      post tickets_pass_checkout_path(org: "starsandgarters", pass: punch_card.slug), params: { quantity: 1 }
      purchase = TicketPurchase.order(:id).last
      get tickets_pass_purchase_path(token: purchase.token, pay: pay)
      purchase.update_columns(created_at: 10.seconds.ago)
      purchase
    end

    it "brings the credits a share with each payment, and a plan that ends keeps the credits paid for" do
      purchase = start_card!(pay: "4")
      get tickets_pass_purchase_path(token: purchase.token)
      expect(response.body).to include("How would you like to pay?", "I agree to these four payments on the card I pay with today.",
                                       "Your credits arrive with each payment, a share at a time.", "you keep the credits you&#39;ve paid for")
      post tickets_pass_purchase_pay_path(token: purchase.token), params: { buyer_name: "Maya Ellis", buyer_email: "maya.ellis@example.com", plan_ok: "1", pay_choice: "4" }, as: :json
      plan = Ticketing::SeatPayments.plan_for(purchase)
      expect(intents.first).to include(amount: plan.payments.first.total_cents, setup_future_usage: "off_session")
      perform_enqueued_jobs { get tickets_pass_purchase_done_path(token: purchase.token) }
      holding = purchase.ticket_pass_holdings.sole.reload
      expect(response).to redirect_to(tickets_pass_holding_path(token: holding.token))
      expect(plan.reload.status).to eq("active")
      expect(holding).to have_attributes(status: "active", credits: 8, credits_arrived: 2, credits_left: 2)
      expect(account(:pass_credits_unused)).to eq(2_000)
      expect(account(:payments_on_seats_held)).to eq(0)
      expect(BooksReconciliation.check(org)).to be_empty

      run_day!("2027-02-04")
      expect(holding.reload).to have_attributes(credits_arrived: 4, credits_left: 4)
      expect(account(:pass_credits_unused)).to eq(4_000)

      sign_in_to_account
      expect(response.body).to include("Follies Punch Card", "4 of your 8 credits are on your pass now, and the rest arrive with each payment.", "Pay the rest now")

      declined << true
      run_day!("2027-03-04")
      ActionMailer::Base.deliveries.clear
      run_day!("2027-06-24")
      expect(plan.reload.status).to eq("ended_unpaid")
      expect(holding.reload).to have_attributes(status: "active", credits: 4, credits_arrived: nil, credits_left: 4, price_cents: 4_000)
      expect(purchase.reload.status).to eq("paid")
      expect(refunds).to be_empty
      expect(mail_to_maya("have ended").sole.html_part.body.to_s).to include("You keep the 4 credits you paid for")
      expect(account(:pass_credits_unused)).to eq(4_000)
      expect(BooksReconciliation.check(org)).to be_empty
    end

    it "pays it off and every credit is on the pass" do
      purchase = start_card!(pay: "2")
      post tickets_pass_purchase_pay_path(token: purchase.token), params: { buyer_name: "Maya Ellis", buyer_email: "maya.ellis@example.com", plan_ok: "1", pay_choice: "2" }, as: :json
      perform_enqueued_jobs { get tickets_pass_purchase_done_path(token: purchase.token) }
      plan = Ticketing::SeatPayments.plan_for(purchase)
      run_day!("2027-02-04")
      expect(plan.reload.status).to eq("paid_off")
      expect(purchase.ticket_pass_holdings.sole.reload).to have_attributes(credits_arrived: nil, credits_left: 8)
      expect(purchase.reload).to have_attributes(status: "paid", total_cents: plan.payments.sum(&:total_cents))
      expect(account(:pass_credits_unused)).to eq(8_000)
      expect(BooksReconciliation.check(org)).to be_empty
    end
  end

  describe "a saved card for next season" do
    it "offers the box unchecked, keeps the card, and renews with one button for the amount it names" do
      order = start_season!(pay: nil)
      get tickets_checkout_path(token: order.token)
      expect(response.body).to include("Save my card to renew next season with one button.", "I&#39;m not charged unless I renew")
      expect(response.body).not_to include('name="save_card" id="save_card" value="1" checked')
      pay!(order, save_card: "1", pay_choice: "full")
      expect(intents.first).to include(amount: order.ticket_purchase.total_cents, customer: "cus_maya", setup_future_usage: "off_session")
      perform_enqueued_jobs { get tickets_checkout_done_path(token: order.token) }
      subscription = season.subscriptions.sole
      card = Ticketing::SeasonCards.plans.sole
      expect(card).to have_attributes(status: "active", subject: subscription, email: "maya.ellis@example.com")
      expect(card.consent).to include("words" => Ticketing::SeasonCards::WORDS, "card" => "the Visa ending 4242")
      expect(card.payments).to be_empty
      # Nothing about a saved card is ever charged by the daily run.
      expect { Ticketing::SeatPayments.run!(Date.new(2027, 12, 1)) }.not_to(change { intents.size })

      # Next season opens renewal.
      next_shows = [ "2028-04-12 19:00", "2028-04-19 19:00" ].map { |at| create(:show, production: production, location: location, date_and_time: Time.zone.parse(at)) }
      ProductionTicketingDates.sync!(setup)
      next_tiers = next_shows.map { |s| TicketListing.find_by!(show: s).ticket_tiers.find_by!(source_tier_id: premium.id) }
      next_pass = org.ticket_passes.create!(name: "The 2028 Season", kind: "subscription", price_cents: 12_500, status: "on_sale",
                                            renews_from: season, pass_shows_attributes: next_tiers.map { |t| { ticket_tier_id: t.id } })
      sign_in_as_manager
      perform_enqueued_jobs { post manage_ticket_pass_renewal_path(next_pass), params: { closes_at: 30.days.from_now.strftime("%Y-%m-%dT%H:%M") } }
      expect(subscription.reload.status).to eq("renewal_open")

      get tickets_subscription_path(token: subscription.token)
      price = Ticketing::SeasonCards.price_cents(subscription)
      expect(price).to be > 12_500 * 2
      expect(response.body).to include("Renew with the Visa ending 4242: #{money(price)}", "You aren't charged unless you renew.", "Renew with another card")
      # Pricing the button holds nothing and makes nothing.
      expect(TicketPurchase.where(status: "pending")).to be_empty

      sign_in_to_account
      expect(response.body).to include("The Visa ending 4242 is saved to renew next season with one button.", "Remove card", "Remove your saved card?")

      # A price that moved since the page was drawn is never charged.
      before_count = intents.size
      post tickets_subscription_renew_path(token: subscription.token), params: { card: "saved", amount: price - 100 }
      expect(flash[:alert]).to include("Nothing was charged")
      expect(intents.size).to eq(before_count)

      perform_enqueued_jobs { post tickets_subscription_renew_path(token: subscription.token), params: { card: "saved", amount: price } }
      renewed = next_pass.subscriptions.where.not(status: %w[pending canceled]).sole
      expect(response).to redirect_to(tickets_subscription_path(token: renewed.token))
      expect(intents.last).to include(amount: price, customer: "cus_maya", payment_method: "pm_visa", off_session: true, confirm: true)
      expect(renewed).to have_attributes(status: "active", buyer_email: "maya.ellis@example.com", renewed_from: subscription)
      expect(renewed.seat_labels).to match_array([ "B 3", "B 4" ])
      expect(subscription.reload.status).to eq("renewed")
      expect(renewed.ticket_purchase).to have_attributes(status: "paid", total_cents: price)
      # The card comes along for the season after.
      expect(card.reload).to have_attributes(status: "active", subject: renewed)
      expect(BooksReconciliation.check(org)).to be_empty

      # Remove card: gone, and nothing else changes.
      post tickets_account_remove_card_path(org: "starsandgarters", token: card.token)
      expect(card.reload.status).to eq("stopped")
      expect(card.patron.reload.card_payment_method_id).to be_nil
      expect(renewed.reload.status).to eq("active")
    end

    it "saves nothing when the box is left alone" do
      order = start_season!(pay: nil)
      pay!(order, pay_choice: "full")
      expect(intents.first).not_to include(:customer, :setup_future_usage)
      perform_enqueued_jobs { get tickets_checkout_done_path(token: order.token) }
      expect(TicketPaymentPlan.count).to eq(0)
      expect(order.ticket_purchase.reload.status).to eq("paid")
    end
  end

  it "lets a manager choose a pass's own ways to pay over time" do
    sign_in_as_manager
    fixed = org.ticket_passes.create!(name: "Double Feature", price_cents: 6_000, status: "on_sale", split: "regular_price",
                                      pass_shows_attributes: date_tiers.map { |t| { ticket_tier_id: t.id } })
    get manage_edit_ticket_pass_path(fixed)
    expect(response.body).to include("data-pass-pay-over-time", "Ways to pay over time", "2 payments", "4 payments", "Monthly")
    patch manage_ticket_pass_path(fixed), params: { ticket_pass: { name: "Double Feature", pay_over_time_choices: [ "", "2" ] } }
    expect(fixed.reload.pay_over_time_choices).to eq([ "2" ])
    expect(Ticketing::SeatPayments.allowed(fixed)).to eq([ "2" ])
    patch manage_ticket_pass_path(fixed), params: { ticket_pass: { name: "Double Feature", pay_over_time_choices: [ "", "2", "4", "monthly" ] } }
    expect(fixed.reload.pay_over_time_choices).to be_nil
    patch manage_ticket_pass_path(fixed), params: { ticket_pass: { name: "Double Feature", pay_over_time_choices: [ "" ] } }
    expect(fixed.reload.pay_over_time_choices).to eq([])
    expect(Ticketing::SeatPayments.allowed(fixed)).to be_empty
  end
end
