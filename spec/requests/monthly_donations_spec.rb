# frozen_string_literal: true

require "rails_helper"

# Monthly donations (the 1.7 plan's §7): "Give once" or "Give monthly" on
# the donation page and a campaign's page, the unchecked box at checkout,
# a TicketDonation for each month charged to the saved card, a receipt for
# each with the way to stop, Your account, and three tries on a failed card.
RSpec.describe "Monthly donations", type: :request do
  include ActiveJob::TestHelper
  include ActiveSupport::Testing::TimeHelpers

  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters", donations_enabled: true) } }
  let(:intents) { [] }
  let(:card_fails) { [] }

  before do
    allow(Stripe::Customer).to receive(:create).and_return(Stripe::Customer.construct_from(id: "cus_maya"))
    allow(Stripe::PaymentMethod).to receive(:retrieve).and_return(Stripe::PaymentMethod.construct_from(id: "pm_visa", card: { brand: "visa", last4: "4242" }))
    allow(Stripe::PaymentMethod).to receive(:detach)
    allow(Stripe::PaymentIntent).to receive(:create) do |params, _options|
      raise Stripe::CardError.new("Your card was declined.", nil) if card_fails.any? && params[:off_session]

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

  def doc = Nokogiri::HTML(response.body)

  def start!(params = { amount: "25", often: "monthly" })
    post tickets_give_path(org: "starsandgarters"), params: params
    TicketPurchase.order(:id).last
  end

  def pay!(purchase, extra = {})
    purchase.update_columns(created_at: 10.seconds.ago)
    post tickets_donation_purchase_pay_path(token: purchase.token), params: { buyer_name: "Maya Ellis", buyer_email: "maya.ellis@example.com" }.merge(extra), as: :json
    response.parsed_body
  end

  # Give $25 monthly, fees not covered, through to the thank-you page.
  def give_monthly!
    purchase = start!
    patch tickets_donation_purchase_donation_path(token: purchase.token), params: { amount: "25", covered: false }, as: :json
    pay!(purchase, give_monthly: "1")
    perform_enqueued_jobs { get tickets_donation_purchase_done_path(token: purchase.token) }
    purchase.reload
  end

  def sign_in_to_account
    perform_enqueued_jobs { post tickets_account_code_path(org: "starsandgarters"), params: { email: "maya.ellis@example.com" } }
    code = ActionMailer::Base.deliveries.last.subject[/\d{6}/]
    post tickets_account_verify_path(org: "starsandgarters"), params: { email: "maya.ellis@example.com", code: code }
    get tickets_account_path(org: "starsandgarters")
  end

  it "asks how often on the donation page, and only where cards can be saved" do
    get tickets_give_path(org: "starsandgarters")
    expect(doc.at_css("[data-give-how-often]").text.squish).to eq("How often? Give once Give monthly")
    expect(doc.at_css("input[name='often'][value='once']")["checked"]).to be_present
    expect(doc.at_css("input[name='often'][value='monthly']")["checked"]).to be_nil
    expect(response.body).to include("Choose an amount for each month", "agree to the monthly donation", "You can stop it any time from any receipt.")

    allow(Patrons).to receive(:for?).and_return(false)
    get tickets_give_path(org: "starsandgarters")
    expect(doc.at_css("[data-give-how-often]")).to be_nil
    expect(start!.then { |purchase| Ticketing::MonthlyGiving.plan_for(purchase.ticket_donations.sole) }).to be_nil
  end

  it "gives once as before: no plan, no saved card" do
    purchase = start!(amount: "25", often: "once")
    patch tickets_donation_purchase_donation_path(token: purchase.token), params: { amount: "25", covered: false }, as: :json
    get tickets_donation_purchase_path(token: purchase.token)
    expect(response.body).not_to include("data-monthly-donation-box", "each month")
    pay!(purchase)
    expect(intents.first).not_to include(:customer, :setup_future_usage)
    expect(TicketPaymentPlan.count).to eq(0)
  end

  it "shows a monthly checkout: each month, Total today, an unchecked box, and the button" do
    purchase = start!
    get tickets_donation_purchase_path(token: purchase.token)
    expect(response.body).to include("A monthly donation to Stars &amp; Garters")
    expect(doc.at_css("[data-checkout-target='summary']").text.squish).to eq("Donation, each month $25.00 Total today $25.00")
    box = doc.at_css("[data-monthly-donation-box]")
    expect(box.at_css("input[name='give_monthly']")["checked"]).to be_nil
    expect(box.text.squish).to eq("Give $25 each month. We'll charge $25 to the card I pay with today, and again on the #{Date.current.day.ordinalize} of each month#{', or the last day of a shorter month' if Date.current.day > 28}, " \
                                  "until I stop it. I can stop it any time from any receipt. Each month's donation has its own receipt, with a Stop giving monthly link.")
    expect(doc.at_css("[data-checkout-target='submit']").text.squish).to eq("Give $25.00 monthly")

    # Covering the fees changes what the box says, and it comes back unchecked.
    patch tickets_donation_purchase_donation_path(token: purchase.token), params: { amount: "25", covered: true }, as: :json
    body = response.parsed_body
    expect(Nokogiri::HTML(body["summary_html"]).text.squish).to eq("Donation, each month, fees covered $27.00 Total today $27.00")
    expect(Nokogiri::HTML(body["consent_html"]).text.squish).to include("Give $27 each month. We'll charge $27 to the card I pay with today")
  end

  it "needs the box checked, keeps the proof, saves the card, and starts the plan when the first month is given" do
    purchase = start!
    patch tickets_donation_purchase_donation_path(token: purchase.token), params: { amount: "25", covered: false }, as: :json
    expect(pay!(purchase)["error"]).to eq("Check the box to give monthly.")
    expect(intents).to be_empty

    expect(pay!(purchase, give_monthly: "1")).to eq("client_secret" => "secret_1")
    expect(intents.first).to include(amount: 2_500, customer: "cus_maya", setup_future_usage: "off_session", description: "Monthly donation · Stars & Garters")

    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs { get tickets_donation_purchase_done_path(token: purchase.token) }
    donation = purchase.ticket_donations.sole
    expect(donation).to have_attributes(status: "paid", total_cents: 2_500, donor_email: "maya.ellis@example.com")
    plan = TicketPaymentPlan.sole
    expect(plan).to have_attributes(kind: "donation_monthly", status: "active", subject: nil, email: "maya.ellis@example.com", name: "Maya Ellis",
                                    amount_cents: 2_500, next_due_on: Date.current >> 1)
    expect(plan.consent).to include("words" => a_string_including("Give $25 each month.", "until I stop it"), "card" => "the Visa ending 4242", "email" => "maya.ellis@example.com")
    expect(plan.consent["at"]).to be_present
    expect(plan.patron).to have_attributes(stripe_customer_id: "cus_maya", card_payment_method_id: "pm_visa", card_last4: "4242")
    expect(plan.payments.map { |payment| [ payment.status, payment.due_on, payment.made ] }).to eq([ [ "paid", Date.current, donation ], [ "due", Date.current >> 1, nil ] ])
    expect(donation.patron).to eq(plan.patron)

    # One email: the month's receipt, with the way to stop. Never the plain thank-you too.
    mail = ActionMailer::Base.deliveries.sole
    expect(mail.subject).to eq("Thank you for your monthly donation to Stars & Garters")
    body = mail.html_part&.body&.to_s || mail.body.to_s
    expect(body).to include("Thank you for your donation of $25.00", "the Visa ending 4242", "The next one is on #{(Date.current >> 1).strftime('%B %-d, %Y')}",
                            "Stop giving monthly", "/tickets/monthly-donation/#{plan.token}")
    expect(BooksReconciliation.check(org)).to eq([])
  end

  it "gives each month as a donation of its own, on the saved card, with its own receipt" do
    first = give_monthly!.ticket_donations.sole
    plan = TicketPaymentPlan.sole

    travel_to((Date.current >> 1).to_time + 9.hours) do
      ActionMailer::Base.deliveries.clear
      perform_enqueued_jobs { MembershipSweepJob.perform_now }
      expect(intents.last).to include(amount: 2_500, customer: "cus_maya", payment_method: "pm_visa", confirm: true, off_session: true)
      second = TicketDonation.order(:id).last
      expect(second).not_to eq(first)
      expect(second).to have_attributes(status: "paid", channel: "page", amount_cents: 2_500, total_cents: 2_500, donor_email: "maya.ellis@example.com",
                                        donor_name: "Maya Ellis", patron_id: plan.patron_id)
      expect(OrgCashEntry.where(source: second, entry_type: "donation").sum(:amount_cents)).to eq(second.org_net_cents)
      expect(plan.reload.payments.map(&:status)).to eq(%w[paid paid due])
      expect(plan.payments.second).to have_attributes(made: second, total_cents: 2_500, org_net_cents: second.org_net_cents, stripe_payment_intent_id: "pi_2")
      expect(plan.payments.last.due_on).to eq(plan.payments.first.due_on >> 2)
      expect(ActionMailer::Base.deliveries.map(&:subject)).to eq([ "Thank you for your monthly donation to Stars & Garters" ])
      expect(BooksReconciliation.check(org)).to eq([])

      # The same day again charges nothing more.
      expect { MembershipSweepJob.perform_now }.not_to(change { intents.size })
      expect(org.ticket_donations.given.count).to eq(2)
    end
  end

  it "gives to the campaign it was started on, each month" do
    org.nonprofit_status.answer!(true, details: { kind: "c3" }, payer: { legal_name: "Stars & Garters Inc.", ein: "367104821" })
    fund = org.funds.create!(name: "New lighting rig", kind: "donor")
    campaign = org.donation_campaigns.create!(name: "New lighting rig", purpose: "LED lights for the main stage", goal_cents: 3_000_000, fund: fund)

    get donation_campaign_page_path(code: campaign.short_code!)
    expect(doc.at_css("[data-give-how-often]")).to be_present
    post donation_campaign_page_path(code: campaign.short_code), params: { amount: "25", often: "monthly", donor_name: "Maya Ellis", donor_email: "maya.ellis@example.com" }
    purchase = TicketPurchase.order(:id).last
    patch tickets_donation_purchase_donation_path(token: purchase.token), params: { amount: "25", covered: false }, as: :json
    pay!(purchase, give_monthly: "1")
    get tickets_donation_purchase_done_path(token: purchase.token)
    expect(TicketPaymentPlan.sole).to have_attributes(status: "active", donation_campaign_id: campaign.id)

    travel_to((Date.current >> 1).to_time + 9.hours) do
      MembershipSweepJob.perform_now
      expect(TicketDonation.order(:id).last).to have_attributes(status: "paid", donation_campaign_id: campaign.id, fund_id: fund.id)
      expect(BooksReconciliation.check(org)).to eq([])
    end
  end

  it "stops from Your account and from a receipt's link, and nothing more is charged" do
    give_monthly!
    plan = TicketPaymentPlan.sole

    sign_in_to_account
    card = doc.at_css("[data-account-monthly-gift]")
    expect(card.text.squish).to include("Monthly donation", "You give $25 each month on the Visa ending 4242.",
                                        "The next donation is on #{(Date.current >> 1).strftime('%B %-d, %Y')}.", "Change card", "Stop giving monthly")
    expect(response.body).to include("Stop giving monthly?", "Your card won't be charged again. Everything you've given stays given")

    # A receipt's link opens the donation's own page, with no sign-in.
    reset!
    get tickets_monthly_donation_path(token: plan.token)
    expect(doc.at_css("[data-monthly-donation='active']").text.squish).to include("You give $25 each month to Stars & Garters on the Visa ending 4242.")

    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs { post tickets_stop_monthly_donation_path(token: plan.token) }
    expect(response).to redirect_to(tickets_monthly_donation_path(token: plan.token))
    expect(plan.reload).to have_attributes(status: "stopped")
    expect(plan.payments.map(&:status)).to eq(%w[paid canceled])
    expect(plan.patron.reload.card_payment_method_id).to be_nil
    expect(Stripe::PaymentMethod).to have_received(:detach).with("pm_visa")
    expect(ActionMailer::Base.deliveries.map(&:subject)).to eq([ "Your monthly donation to Stars & Garters has stopped" ])
    follow_redirect!
    expect(doc.at_css("[data-monthly-donation='stopped']").text.squish).to include("This monthly donation has stopped", "The donation you gave stays given.")

    travel_to((Date.current >> 1).to_time + 9.hours) do
      expect { MembershipSweepJob.perform_now }.not_to(change { intents.size })
    end
  end

  it "stops from Your account's own button" do
    give_monthly!
    plan = TicketPaymentPlan.sole
    sign_in_to_account
    post tickets_account_stop_plan_path(org: "starsandgarters", token: plan.token)
    expect(flash[:notice]).to eq("Your monthly donation has stopped. You won't be charged again.")
    expect(plan.reload.status).to eq("stopped")
    get tickets_account_path(org: "starsandgarters")
    expect(doc.at_css("[data-account-monthly-gift]")).to be_nil
  end

  it "tries a failed card three times over 7 days, then stops with a note to the giver" do
    give_monthly!
    plan = TicketPaymentPlan.sole
    due = Date.current >> 1
    card_fails << true

    subjects = []
    [ 0, 1, 3, 6, 7 ].each do |days|
      travel_to((due + days).to_time + 9.hours) do
        ActionMailer::Base.deliveries.clear
        perform_enqueued_jobs { MembershipSweepJob.perform_now }
        subjects << ActionMailer::Base.deliveries.map(&:subject)
      end
    end
    didnt = "Your monthly donation to Stars & Garters didn't go through"
    expect(subjects).to eq([ [ didnt ], [], [ didnt ], [], [ "Your monthly donation to Stars & Garters has stopped" ] ])
    expect(plan.reload).to have_attributes(status: "ended_unpaid")
    expect(plan.payments.last).to have_attributes(status: "canceled", tries: 3, failure: "Your card was declined.")
    expect(org.ticket_donations.given.count).to eq(1)
    expect(org.ticket_donations.where(status: "pending").count).to eq(0)
    expect(plan.patron.reload.card_payment_method_id).to be_nil
    expect(BooksReconciliation.check(org)).to eq([])
  end
end
