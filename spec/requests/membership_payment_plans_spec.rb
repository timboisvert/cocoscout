# frozen_string_literal: true

require "rails_helper"

# Renewing a membership on the member's card, and a membership paid monthly
# (the 1.7 plan's §7): the box at checkout, the saved card, the charge on
# its date, three tries, stopping, and Your account.
RSpec.describe "Membership renewals and monthly payments", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters", members_renew_on_card: true, members_pay_monthly: true) } }
  let!(:level) do
    org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale", discount_percent: 10, renews_on_card: true, pays_monthly: true)
  end
  let(:intents) { [] }

  before do
    allow(Stripe::Customer).to receive(:create).and_return(Stripe::Customer.construct_from(id: "cus_maya"))
    allow(Stripe::PaymentMethod).to receive(:retrieve).and_return(Stripe::PaymentMethod.construct_from(id: "pm_visa", card: { brand: "visa", last4: "4242" }))
    allow(Stripe::PaymentMethod).to receive(:detach)
    allow(Stripe::PaymentIntent).to receive(:create) do |params, _options|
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
  end

  def join!(extra = {}, pay: nil)
    post tickets_members_join_path(org: "starsandgarters"), params: { level_id: level.id }
    purchase = TicketPurchase.order(:id).last
    get tickets_membership_purchase_path(token: purchase.token, pay: pay) if pay
    purchase.update_columns(created_at: 10.seconds.ago)
    post tickets_membership_purchase_pay_path(token: purchase.token), params: { buyer_name: "Maya Ellis", buyer_email: "maya.ellis@example.com" }.merge(extra), as: :json
    [ purchase.reload, response.parsed_body ]
  end

  def finish!(purchase)
    perform_enqueued_jobs { get tickets_membership_purchase_done_path(token: purchase.token) }
    purchase.ticket_memberships.first.reload
  end

  def sign_in_to_account
    perform_enqueued_jobs { post tickets_account_code_path(org: "starsandgarters"), params: { email: "maya.ellis@example.com" } }
    code = ActionMailer::Base.deliveries.last.subject[/\d{6}/]
    post tickets_account_verify_path(org: "starsandgarters"), params: { email: "maya.ellis@example.com", code: code }
    get tickets_account_path(org: "starsandgarters")
  end

  it "offers the box only when the settings page and the level both allow it" do
    post tickets_members_join_path(org: "starsandgarters"), params: { level_id: level.id }
    follow_redirect!
    expect(response.body).to include("data-renewal-box", "Renew automatically each year.", "unless I stop it first", "I can stop it any time from my account.",
                                     "We'll remind you 40 days and 14 days before.", "data-pay-choice", "Pay for a year", "Pay monthly")
    expect(response.body).not_to include('name="renew" id="renew" value="1" checked')

    profile.update!(members_renew_on_card: false, members_pay_monthly: false)
    post tickets_members_join_path(org: "starsandgarters"), params: { level_id: level.id }
    follow_redirect!
    expect(response.body).not_to include("data-renewal-box", "data-pay-choice")
  end

  it "joins without the box checked: nothing is saved and nothing renews" do
    purchase, = join!
    membership = finish!(purchase)
    expect(membership).to have_attributes(status: "active", renews: false, pay_mode: "full")
    expect(TicketPaymentPlan.count).to eq(0)
    expect(intents.first).not_to include(:customer, :setup_future_usage)
  end

  it "renews on the card: the proof kept, the reminders, the charge on its date, and the next term" do
    purchase, = join!({ renew: "1" })
    expect(intents.first).to include(customer: "cus_maya", setup_future_usage: "off_session")
    membership = finish!(purchase)
    plan = TicketPaymentPlan.sole
    expect(plan).to have_attributes(status: "active", kind: "membership_renewal", email: "maya.ellis@example.com", amount_cents: purchase.total_cents,
                                    next_due_on: membership.ends_on + 1)
    expect(plan.consent).to include("words" => a_string_including("Renew automatically each year.", "unless I stop it first"), "card" => "the Visa ending 4242")
    expect(plan.patron).to have_attributes(stripe_customer_id: "cus_maya", card_payment_method_id: "pm_visa", card_last4: "4242")
    expect(plan.payments.sole).to have_attributes(status: "due", due_on: membership.ends_on + 1)

    sign_in_to_account
    expect(response.body).to include("Renewal", "Your membership renews on #{(membership.ends_on + 1).strftime('%B %-d, %Y')}", "the Visa ending 4242",
                                     "Change card", "Stop renewing", "If you stop renewing, you stay a member through")

    # 40 days before: the first reminder, once. The by-hand reminders stay quiet.
    travel_to(membership.ends_on - 39.days) do
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs { 2.times { MembershipSweepJob.perform_now } }
      expect(ActionMailer::Base.deliveries.map(&:subject)).to eq([ "Your Stars & Garters membership renews on #{(membership.ends_on + 1).strftime('%B %-d, %Y')}" ])
    end

    # The renewal date: charged with the buyer away, settled as a membership sale.
    travel_to((membership.ends_on + 1).to_time + 9.hours) do
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs { MembershipSweepJob.perform_now }
      charge = intents.last
      expect(charge).to include(amount: purchase.total_cents, customer: "cus_maya", payment_method: "pm_visa", confirm: true, off_session: true)
      renewal = TicketMembership.order(:id).last
      expect(renewal).to have_attributes(status: "active", renewed_from_id: membership.id, starts_on: membership.ends_on + 1, renews: true)
      expect(membership.reload.status).to eq("renewed")
      expect(plan.reload).to have_attributes(status: "active", subject: renewal, next_due_on: renewal.ends_on + 1)
      expect(plan.payments.map(&:status)).to eq(%w[paid due])
      expect(OrgCashEntry.where(source: renewal, entry_type: "membership_sale").sum(:amount_cents)).to eq(renewal.org_net_cents)
      expect(ActionMailer::Base.deliveries.map(&:subject)).to eq([ "Your Stars & Garters membership renewed" ])
      expect(BooksReconciliation.check(org)).to eq([])

      # The same day again charges nothing more.
      expect { MembershipSweepJob.perform_now }.not_to(change { intents.size })
    end
  end

  it "pays monthly: a twelfth each month, perks while it's paid, and stopping keeps the month paid for" do
    purchase, body = join!({}, pay: "monthly")
    expect(body["error"]).to include("Check the box to pay monthly")
    post tickets_membership_purchase_pay_path(token: purchase.token), params: { buyer_name: "Maya Ellis", buyer_email: "maya.ellis@example.com", monthly_ok: "1" }, as: :json
    purchase.reload
    membership = finish!(purchase)
    expect(membership).to have_attributes(status: "active", pay_mode: "monthly", price_cents: 1_000, ends_on: Date.current + 1.month - 1.day)
    plan = TicketPaymentPlan.sole
    expect(plan).to have_attributes(kind: "membership_monthly", status: "active", amount_cents: purchase.total_cents)
    expect(plan.consent["words"]).to include("Charge my card each month.", "until I stop")

    travel_to((membership.ends_on + 1).to_time + 9.hours) do
      perform_enqueued_jobs { MembershipSweepJob.perform_now }
      month_two = TicketMembership.order(:id).last
      expect(month_two).to have_attributes(status: "active", price_cents: 1_000, pay_mode: "monthly", ends_on: membership.ends_on + 1.month)
      expect(ActionMailer::Base.deliveries.last.subject).to include("membership payment")

      sign_in_to_account
      expect(response.body).to include("Member since #{membership.starts_on.strftime('%B %-d, %Y')}", "Your payments", "per month on the Visa ending 4242",
                                       "The next payment is on #{(month_two.ends_on + 1).strftime('%B %-d, %Y')}", "Stop paying monthly")

      post tickets_account_stop_plan_path(org: "starsandgarters", token: plan.token)
      expect(flash[:notice]).to include("You won't be charged again.", month_two.ends_on.strftime("%B %-d, %Y"))
      expect(plan.reload.status).to eq("stopped")
      expect(month_two.reload).to have_attributes(status: "active", renews: false)
      expect(plan.patron.reload.card_payment_method_id).to be_nil
    end

    travel_to((membership.ends_on + 1.month + 2.days).to_time) do
      expect { MembershipSweepJob.perform_now }.not_to(change { intents.size })
      expect(TicketMembership.order(:id).last.status).to eq("expired")
    end
  end

  it "tries a failed card three times over 7 days, then ends with nothing more charged" do
    purchase, = join!({ renew: "1" })
    membership = finish!(purchase)
    plan = TicketPaymentPlan.sole
    declined = Stripe::CardError.new("Your card was declined.", nil, code: "card_declined")
    allow(Stripe::PaymentIntent).to receive(:create).and_raise(declined)
    due = membership.ends_on + 1

    tries = lambda do |day|
      travel_to(day.to_time + 9.hours) { perform_enqueued_jobs { MembershipSweepJob.perform_now } }
      plan.reload.payments.first.tries
    end
    ActionMailer::Base.deliveries.clear
    expect(tries.call(due)).to eq(1)
    expect(tries.call(due + 1)).to eq(1)
    expect(membership.reload.status).to eq("active")
    expect(tries.call(due + 3)).to eq(2)
    expect(tries.call(due + 7)).to eq(3)
    expect(plan.reload.status).to eq("ended_unpaid")
    expect(ActionMailer::Base.deliveries.map(&:subject)).to eq([ "Your Stars & Garters membership payment didn't go through" ] * 2 + [ "Your Stars & Garters membership wasn't renewed" ])
    # While the card was being tried the membership wasn't ended under it; now it is.
    expect(membership.reload).to have_attributes(status: "expired", renews: false)
    expect(plan.patron.reload.card_payment_method_id).to be_nil
  end

  it "never charges a higher price than the one agreed to" do
    purchase, = join!({ renew: "1" })
    membership = finish!(purchase)
    level.update!(price_cents: 15_000)
    count = intents.size
    travel_to((membership.ends_on + 1).to_time + 9.hours) do
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs { MembershipSweepJob.perform_now }
    end
    expect(intents.size).to eq(count)
    expect(TicketPaymentPlan.sole.status).to eq("stopped")
    expect(ActionMailer::Base.deliveries.last.body.encoded).to include("nothing was charged", "we only charge a new price when you agree to it")
  end

  it "keeps another person's plan out of reach" do
    purchase, = join!({ renew: "1" })
    finish!(purchase)
    plan = TicketPaymentPlan.sole
    reset!
    post tickets_account_stop_plan_path(org: "starsandgarters", token: plan.token)
    expect(response).to have_http_status(:not_found)
    expect(plan.reload.status).to eq("active")
  end
end
