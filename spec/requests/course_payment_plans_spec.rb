# frozen_string_literal: true

require "rails_helper"

# Paying for a course over time (1.7, CoursePaymentPlans): Courses settings
# let students, a course or a run with its own prices chooses the ways, the
# student chooses one at checkout and agrees with an unchecked box, and the
# payments are charged a month apart. A missed payment pauses nothing.
RSpec.describe "Paying for a course over time", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:course) { create(:production, organization: org, name: "Improv Level One", production_type: "course") }
  let!(:run) { create(:course_offering, production: course, title: "Improv Level One", price_cents: 32_000, capacity: 8, status: "open") }
  let!(:first_class) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: Time.zone.local(2027, 6, 7, 18, 0)) }
  let(:student) { create(:user, password: password) }
  let!(:person) { create(:person, user: student, email: student.email_address, name: "Maya Ellis") }

  before do
    travel_to Time.zone.local(2027, 2, 1, 12, 0)
    create(:organization_role, :manager, user: owner, organization: org)
    TicketTaxSetting.save!(org, kind: "courses", name: "Sales tax", percent: "8", mode: "added")
    org.update!(course_pay_over_time: true, course_pay_over_time_choices: %w[2 4 monthly])
    allow(Stripe::PaymentMethod).to receive(:retrieve).and_return(Stripe::PaymentMethod.construct_from(id: "pm_1", card: { brand: "visa", last4: "4242" }))
    allow(Stripe::PaymentMethod).to receive(:detach)
    allow(Stripe::Charge).to receive(:retrieve) { |id| Stripe::Charge.construct_from(id: id, balance_transaction: "txn_#{id}") }
    allow(Stripe::BalanceTransaction).to receive(:retrieve) { |id| Stripe::BalanceTransaction.construct_from(id: id, fee: 300) }
  end

  def doc = Nokogiri::HTML(response.body)

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  def here(registration) = { code: run.short_code, token: registration.token }

  # The student holds a seat and chooses a way to pay.
  def hold(way = nil)
    sign_in(student)
    post my_course_checkout_path(code: run.short_code)
    registration = run.course_registrations.order(:id).last
    post my_course_checkout_plan_path(way: way, **here(registration)) if way
    travel 5.seconds
    registration
  end

  # Checks the box, pays the first payment, and comes back.
  def pay_first(registration, intent: "pi_1")
    plan = CoursePaymentPlans.pending_for(registration)
    first = plan.payments.first.total_cents
    allow(Stripe::Customer).to receive(:create).and_return(Stripe::Customer.construct_from(id: "cus_1"))
    expect(Stripe::PaymentIntent).to receive(:create)
      .with(hash_including(amount: first, customer: "cus_1", setup_future_usage: "off_session"), anything)
      .and_return(Stripe::PaymentIntent.construct_from(id: intent, status: "requires_payment_method", client_secret: "#{intent}_secret", amount: first))
    post my_course_checkout_pay_path(**here(registration)), params: { agree_payments: "1" }, as: :json
    expect(response.parsed_body["client_secret"]).to eq("#{intent}_secret")
    allow(Stripe::PaymentIntent).to receive(:retrieve).with(intent)
      .and_return(Stripe::PaymentIntent.construct_from(id: intent, status: "succeeded", latest_charge: "ch_1", amount: first, payment_method: "pm_1", customer: "cus_1"))
    get my_course_checkout_done_path(**here(registration))
    registration.reload
  end

  # The daily run, with the card answering yes or no.
  def run_day(succeed: true, intent: "pi_later")
    if succeed
      allow(Stripe::PaymentIntent).to receive(:create) do |params, _|
        Stripe::PaymentIntent.construct_from(id: "#{intent}_#{params[:metadata][:ticket_plan_payment_id]}", status: "succeeded", latest_charge: "ch_#{params[:metadata][:ticket_plan_payment_id]}")
      end
    else
      allow(Stripe::PaymentIntent).to receive(:create).and_raise(Stripe::CardError.new("Your card was declined.", nil))
    end
    CoursePaymentPlans.run!(Date.current)
  end

  describe "what's offered" do
    it "is off until Courses settings enable it, with the ways a student can choose" do
      org.update!(course_pay_over_time: false, course_pay_over_time_choices: [])
      sign_in(owner)
      get manage_course_settings_section_path(section: "fees")
      card = doc.at_css("[data-settings-card='course-pay-over-time']")
      expect(card.text.squish).to include("Paying over time", "Can students pay for a course over time?", "Off until you enable it.",
                                          "2 payments", "4 payments", "Every month until it starts",
                                          "A missed payment pauses nothing by itself: the course's producer sees it on the roster and chooses.")
      expect(card.text).not_to match(/turn it on|Stripe|!/)

      patch manage_course_settings_pay_over_time_path, params: { course_pay_over_time: "1" }
      expect(flash[:alert]).to eq("Choose at least one way students can pay over time.")
      patch manage_course_settings_pay_over_time_path, params: { course_pay_over_time: "1", ways: %w[2 monthly bogus] }
      expect(flash[:notice]).to eq("Saved. Students can pay for a course over time.")
      expect([ org.reload.course_pay_over_time?, org.course_pay_over_time_choices ]).to eq([ true, %w[2 monthly] ])

      patch manage_course_settings_pay_over_time_path, params: { course_pay_over_time: "0" }
      expect(org.reload.course_pay_over_time?).to be(false)
      expect(CoursePaymentPlans.ways(run)).to eq([])
    end

    it "lets a course, and a run with its own prices, choose for itself within what settings allow" do
      sign_in(owner)
      get manage_course_setup_path(course, section: "price")
      expect(doc.at_css("[data-settings-card='pay-over-time']").text.squish).to include("Paying over time", "2 payments", "4 payments", "Every month until it starts")
      expect(CoursePaymentPlans.ways(run)).to eq(%w[2 4 monthly])

      patch manage_course_setup_path(course), params: { card: "payments", own_ways: "1", ways: %w[2] }
      expect(CoursePaymentPlans.ways(run.reload)).to eq(%w[2])

      # A run chooses only where its prices are set: with its own prices.
      patch manage_course_offering_pay_over_time_path(run), params: { own_ways: "1", ways: %w[4] }
      expect(CoursePaymentPlans.ways(run.reload)).to eq(%w[2])
      run.update!(own_prices: true)
      expect(CoursePaymentPlans.ways(run)).to eq(%w[4])
      patch manage_course_offering_pay_over_time_path(run), params: { own_ways: "1" }
      expect(flash[:notice]).to eq("Saved. This run's students pay in full.")
      expect(CoursePaymentPlans.ways(run.reload)).to eq([])
      patch manage_course_offering_pay_over_time_path(run), params: { own_ways: "0" }
      expect(CoursePaymentPlans.ways(run.reload)).to eq(%w[2])

      # Never more than settings allow.
      org.update!(course_pay_over_time_choices: %w[4])
      expect(CoursePaymentPlans.ways(run.reload)).to eq([])
    end

    it "offers only the ways there's time for before the first session" do
      registration = hold
      # February 1 to June 7: payments on Feb 1, Mar 1, Apr 1, May 1, Jun 1.
      expect(CoursePaymentPlans.choices(registration).map { |choice| [ choice.key, choice.count ] }).to eq([ [ "2", 2 ], [ "4", 4 ], [ "monthly", 5 ] ])

      travel_to Time.zone.local(2027, 3, 10, 12, 0)
      # March 10, April 10, May 10: monthly is three payments, and four don't fit.
      expect(CoursePaymentPlans.choices(registration).map { |choice| [ choice.key, choice.count ] }).to eq([ [ "2", 2 ], [ "monthly", 3 ] ])

      travel_to Time.zone.local(2027, 5, 20, 12, 0)
      expect(CoursePaymentPlans.choices(registration)).to eq([])
      get my_course_checkout_show_path(**here(registration))
      expect(doc.at_css("[data-pay-over-time]")).to be_nil
    end
  end

  describe "at checkout" do
    it "shows each payment, and takes the first only with the box checked" do
      registration = hold
      get my_course_checkout_show_path(**here(registration))
      card = doc.at_css("[data-pay-over-time='full']")
      expect(card.text.squish).to include("How would you like to pay?", "Pay in full", "2 payments", "4 payments", "Monthly")
      expect(card.at_css("[data-pay-schedule]")).to be_nil

      post my_course_checkout_plan_path(way: "4", **here(registration))
      follow_redirect!
      plan = CoursePaymentPlans.pending_for(registration)
      payments = plan.payments.to_a
      # $320.00 and $25.60 of tax, in four: equal shares, the tax set aside from the first.
      expect(payments.map(&:amount_cents)).to eq([ 8_640, 8_640, 8_640, 8_640 ])
      expect(payments.map(&:tax_cents)).to eq([ 2_560, 0, 0, 0 ])
      expect(payments.map(&:due_on)).to eq([ Date.new(2027, 2, 1), Date.new(2027, 3, 1), Date.new(2027, 4, 1), Date.new(2027, 5, 1) ])
      expect(payments.map(&:platform_fee_cents).uniq).to eq([ CoursePricing.fee_cents(org) ])

      card = doc.at_css("[data-pay-over-time='4']")
      each = ActionController::Base.helpers.number_to_currency(payments.first.total_cents / 100.0)
      expect(card.at_css("[data-pay-schedule]").text.squish).to include("Today #{each}", "Monday, March 1 #{each}", "Saturday, May 1 #{each}", "Total")
      expect(card.text.squish).to include("Four payments a month apart, with no interest.", "We'll remind you 3 days before each one.",
                                          "I agree to these four payments on the card I enter today.")
      expect(card.at_css("input[name='agree_payments']")["checked"]).to be_nil
      expect(doc.at_css("form[data-controller='checkout']")["data-checkout-amount-value"]).to eq(payments.first.total_cents.to_s)
      expect(response.body).to include("Pay #{each}")

      expect(Stripe::PaymentIntent).not_to receive(:create)
      post my_course_checkout_pay_path(**here(registration)), as: :json
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to eq("Check the box to agree to the payments, or choose Pay in full.")

      # Back to paying in full: the plan is gone.
      post my_course_checkout_plan_path(way: "full", **here(registration))
      expect(CoursePaymentPlans.plan_for(registration)).to be_nil
    end

    it "starts the payments with the first one, keeps the card, and holds the money until the last" do
      registration = hold("2")
      expect { registration = pay_first(registration) }.to have_enqueued_job(CourseRegistrationConfirmationJob)
      expect(registration).to be_confirmed
      plan = CoursePaymentPlans.plan_for(registration)
      first, second = plan.payments.to_a
      expect([ plan.status, plan.next_due_on, first.status, second.status ]).to eq([ "active", Date.new(2027, 3, 1), "paid", "due" ])
      expect(plan.consent).to include("words" => "I agree to these two payments on the card I enter today.", "way" => "2", "card" => "the Visa ending 4242")
      expect([ registration.stripe_customer_id, registration.stripe_payment_method_id ]).to eq([ "cus_1", "pm_1" ])
      # The registration is the whole sale; its fees are the sum of both payments'.
      expect(registration.platform_fee_cents).to eq(first.platform_fee_cents + second.platform_fee_cents)
      expect(registration.total_cents).to eq(first.total_cents + second.total_cents)

      entries = OrgCashEntry.where(organization: org)
      expect(entries.map { |entry| [ entry.source_type, entry.entry_type, entry.amount_cents ] }).to eq([ [ "TicketPlanPayment", "course_registration", first.org_net_cents ] ])
      expect(ChartOfAccounts.account(org, :payments_on_seats_held).natural_balance_cents).to eq(first.amount_cents - first.tax_cents)
      expect(ChartOfAccounts.account(org, :course_income).natural_balance_cents).to eq(0)
      expect(ChartOfAccounts.account(org, :tax_to_remit).natural_balance_cents).to eq(2_560)
      expect(BooksReconciliation.check(org)).to eq([])

      # The student's page lists both.
      get my_course_success_path(**here(registration))
      box = doc.at_css("[data-course-payments='active']")
      expect(box.text.squish).to include("Your payments", "Monday, February 1, 2027 Paid", "Monday, March 1, 2027 Due", "Change card")

      # Three days before: a reminder, once.
      travel_to Time.zone.local(2027, 2, 26, 9, 0)
      expect { run_day }.to have_enqueued_mail(CourseRegistrationMailer, :payment_reminder).once
      expect { run_day }.not_to have_enqueued_mail(CourseRegistrationMailer, :payment_reminder)
      expect(second.reload.status).to eq("due")

      # The day it's due: charged to the saved card, and the course is paid off.
      travel_to Time.zone.local(2027, 3, 1, 9, 0)
      expect(Stripe::PaymentIntent).to receive(:create)
        .with(hash_including(amount: second.total_cents, customer: "cus_1", payment_method: "pm_1", off_session: true, confirm: true),
              { idempotency_key: "plan-payment-#{second.id}-try-1" })
        .and_return(Stripe::PaymentIntent.construct_from(id: "pi_2", status: "succeeded", latest_charge: "ch_2"))
      expect(Stripe::PaymentMethod).to receive(:detach).with("pm_1")
      expect { CoursePaymentPlans.run!(Date.current) }.to have_enqueued_mail(CourseRegistrationMailer, :payment_receipt)
      expect([ plan.reload.status, second.reload.status, registration.reload.stripe_payment_method_id ]).to eq([ "paid_off", "paid", nil ])
      expect(ChartOfAccounts.account(org, :payments_on_seats_held).natural_balance_cents).to eq(0)
      expect(ChartOfAccounts.account(org, :course_income).natural_balance_cents).to eq(32_000)
      expect(OrgCashEntry.where(organization: org).sum(:amount_cents)).to eq(first.org_net_cents + second.org_net_cents)
      expect(BooksReconciliation.check(org)).to eq([])
      expect(CoursePaymentPlans.roster_words(plan)).to eq("Paid in 2 payments")
    end

    it "charges only the first payment when a request is approved, and dates the rest from that day" do
      CourseSetup.ensure!(course).update!(approval_required: true)
      registration = hold("4")
      get my_course_checkout_show_path(**here(registration))
      first = CoursePaymentPlans.pending_for(registration).payments.first.total_cents
      each = ActionController::Base.helpers.number_to_currency(first / 100.0)
      expect(doc.at_css("[data-pay-schedule]").text.squish).to include("When your seat is approved #{each}", "One month later #{each}", "Three months later #{each}")
      expect(doc.at_css("[data-request-note]").text.squish).to include("Your card is saved now, and the first #{each} is charged only if your request is approved. You'll get an email either way.")

      allow(Stripe::Customer).to receive(:create).and_return(Stripe::Customer.construct_from(id: "cus_1"))
      allow(Stripe::SetupIntent).to receive(:create).and_return(Stripe::SetupIntent.construct_from(id: "seti_1", status: "requires_payment_method", client_secret: "seti_1_secret"))
      post my_course_checkout_pay_path(**here(registration)), as: :json
      expect(response.parsed_body["error"]).to eq("Check the box to agree to the payments, or choose Pay in full.")
      post my_course_checkout_pay_path(**here(registration)), params: { agree_payments: "1" }, as: :json
      expect(response.parsed_body["client_secret"]).to eq("seti_1_secret")
      allow(Stripe::SetupIntent).to receive(:retrieve).with("seti_1").and_return(Stripe::SetupIntent.construct_from(id: "seti_1", status: "succeeded", payment_method: "pm_1"))
      get my_course_checkout_done_path(**here(registration))
      expect(registration.reload).to be_requested

      travel_to Time.zone.local(2027, 2, 10, 12, 0)
      sign_in(owner)
      expect(Stripe::PaymentIntent).to receive(:create)
        .with(hash_including(amount: first, customer: "cus_1", payment_method: "pm_1", off_session: true), anything)
        .and_return(Stripe::PaymentIntent.construct_from(id: "pi_1", status: "succeeded", latest_charge: "ch_1"))
      allow(Stripe::PaymentIntent).to receive(:retrieve).with("pi_1").and_return(Stripe::PaymentIntent.construct_from(id: "pi_1", status: "succeeded", payment_method: "pm_1"))
      post manage_course_registration_approve_path(registration)
      expect(registration.reload).to be_confirmed
      plan = CoursePaymentPlans.plan_for(registration)
      expect(plan.status).to eq("active")
      expect(plan.payments.map(&:due_on)).to eq([ Date.new(2027, 2, 10), Date.new(2027, 3, 10), Date.new(2027, 4, 10), Date.new(2027, 5, 10) ])
      expect(plan.payments.map(&:status)).to eq(%w[paid due due due])
      expect(BooksReconciliation.check(org)).to eq([])
    end
  end

  describe "a payment that doesn't go through" do
    let(:registration) { pay_first(hold("2")) }
    let(:plan) { CoursePaymentPlans.plan_for(registration) }
    let(:second) { plan.payments.second }

    it "is tried three times over 7 days, pauses nothing, and the team is notified to choose" do
      registration
      travel_to Time.zone.local(2027, 3, 1, 9, 0)
      expect { run_day(succeed: false) }.to have_enqueued_mail(CourseRegistrationMailer, :payment_failed)
      expect([ second.reload.status, second.tries ]).to eq([ "failed", 1 ])
      travel 2.days
      run_day(succeed: false)
      expect(second.reload.tries).to eq(1)
      travel 1.day
      run_day(succeed: false)
      expect(second.reload.tries).to eq(2)
      expect(CoursePaymentPlans.missed?(plan.reload)).to be(false)
      travel 4.days
      expect(NotificationDeliveryService).to receive(:deliver_to_team)
        .with(hash_including(template_key: "course_payment_missed_team", production: course, variables: hash_including(person_name: "Maya Ellis", course_title: "Improv Level One")))
      run_day(succeed: false)
      expect([ second.reload.status, second.tries, plan.reload.status, registration.reload.status ]).to eq([ "failed", 3, "active", "confirmed" ])
      expect(CoursePaymentPlans.missed?(plan)).to be(true)
      # Nothing more is tried on its own.
      travel 5.days
      allow(Stripe::PaymentIntent).to receive(:create).and_raise("nothing is charged on its own after the third try")
      CoursePaymentPlans.run!(Date.current)
      expect(second.reload.tries).to eq(3)

      sign_in(owner)
      get manage_course_offering_path(run)
      row = doc.at_css("[data-student='#{registration.id}']")
      expect(row.text.squish).to include("Maya Ellis", "1 of 2 payments made, and a payment was missed", "Missed a payment")
      expect(response.body).to include("Try the card again", "Stop the payments", "Refund and remove")
      expect(response.body).not_to include("data-turbo-confirm")

      # Try the card again, and it goes through.
      allow(Stripe::PaymentIntent).to receive(:create).and_return(Stripe::PaymentIntent.construct_from(id: "pi_2", status: "succeeded", latest_charge: "ch_2"))
      post manage_course_offering_retry_payment_path(run, registration)
      expect(flash[:notice]).to eq("Maya Ellis's card was charged #{ActionController::Base.helpers.number_to_currency(second.total_cents / 100.0)}.")
      expect([ second.reload.status, plan.reload.status ]).to eq(%w[paid paid_off])
      expect(BooksReconciliation.check(org)).to eq([])
    end

    it "stops the payments when the team chooses: the student stays, and what was paid is the sale" do
      registration
      sign_in(owner)
      expect(Stripe::PaymentMethod).to receive(:detach).with("pm_1")
      expect { post manage_course_offering_stop_payments_path(run, registration) }.to have_enqueued_mail(CourseRegistrationMailer, :payments_stopped)
      expect(flash[:notice]).to eq("Maya Ellis's payments are stopped. Maya Ellis is still registered, and their card won't be charged again.")
      first = plan.payments.first
      expect([ plan.reload.status, second.reload.status, registration.reload.status ]).to eq(%w[stopped canceled confirmed])
      expect(registration.total_cents).to eq(first.total_cents)
      expect(ChartOfAccounts.account(org, :payments_on_seats_held).natural_balance_cents).to eq(0)
      expect(ChartOfAccounts.account(org, :course_income).natural_balance_cents).to eq(first.amount_cents - first.tax_cents)
      expect(BooksReconciliation.check(org)).to eq([])
      get manage_course_offering_path(run)
      expect(doc.at_css("[data-student='#{registration.id}']").text.squish).to include("1 of 2 payments made, and the payments were stopped")
      travel_to Time.zone.local(2027, 3, 1, 9, 0)
      expect(Stripe::PaymentIntent).not_to receive(:create)
      CoursePaymentPlans.run!(Date.current)
    end

    it "refunds what was paid and never charges the rest when the student is refunded and removed" do
      registration
      first = plan.payments.first
      sign_in(owner)
      expect(Stripe::Refund).to receive(:create).with(hash_including(payment_intent: "pi_1", amount: first.total_cents), anything)
                                                .and_return(Stripe::Refund.construct_from(id: "re_1"))
      post manage_course_offering_refund_registration_path(run, registration)
      expect(flash[:alert]).to be_nil
      expect([ registration.reload.status, plan.reload.status, first.reload.status, second.reload.status ]).to eq(%w[refunded stopped refunded canceled])
      expect([ registration.refunded_cents, first.refunded_cents, first.stripe_refund_ids ]).to eq([ first.total_cents, first.total_cents, [ "re_1" ] ])
      expect(ChartOfAccounts.account(org, :payments_on_seats_held).natural_balance_cents).to eq(0)
      expect(ChartOfAccounts.account(org, :course_income).natural_balance_cents).to eq(0)
      expect(ChartOfAccounts.account(org, :tax_to_remit).natural_balance_cents).to eq(0)
      expect(BooksReconciliation.check(org)).to eq([])
    end

    it "charges a missed payment to a new card as soon as the student saves one" do
      registration
      travel_to Time.zone.local(2027, 3, 1, 9, 0)
      run_day(succeed: false)
      sign_in(student)
      get my_course_success_path(**here(registration))
      expect(doc.at_css("[data-course-payments]").text.squish).to include("didn't go through. You're still registered.", "Change card")

      expect(Stripe::Checkout::Session).to receive(:create).with(hash_including(mode: "setup", customer: "cus_1"))
                                                           .and_return(Stripe::Checkout::Session.construct_from(id: "cs_1", url: "https://checkout.example.com/cs_1"))
      post my_course_checkout_card_path(**here(registration))
      expect(response).to redirect_to("https://checkout.example.com/cs_1")

      allow(Stripe::Checkout::Session).to receive(:retrieve)
        .and_return(Stripe::Checkout::Session.construct_from(id: "cs_1", customer: "cus_1", setup_intent: { id: "seti_9", status: "succeeded", payment_method: "pm_2" }))
      expect(Stripe::PaymentIntent).to receive(:create).with(hash_including(payment_method: "pm_2", amount: second.total_cents), anything)
                                                       .and_return(Stripe::PaymentIntent.construct_from(id: "pi_2", status: "succeeded", latest_charge: "ch_2"))
      get my_course_checkout_card_done_path(session_id: "cs_1", **here(registration))
      expect(flash[:notice]).to eq("Your card is changed. Your payments are charged to the new card from now on.")
      expect([ second.reload.status, plan.reload.status ]).to eq(%w[paid paid_off])
    end
  end

  it "seeds an email or a notification for each notice, in CocoScout's voice" do
    CourseTemplates.ensure!(keys: CourseTemplates::PAYMENT_PLAN_KEYS)
    templates = ContentTemplate.where(key: CourseTemplates::PAYMENT_PLAN_KEYS)
    expect(templates.count).to eq(6)
    expect(templates.find_by(key: "course_payment_missed_team").channel).to eq("message")
    templates.each { |template| expect("#{template.subject} #{template.body}").not_to match(/!|Stripe|\bbuy\b|\bpick\b|\btold\b/) }
  end
end
