# frozen_string_literal: true

require "rails_helper"

# A course that approves each registration (CourseApproval): the student
# saves a card and requests a seat, and is charged only when someone on the
# team approves. A declined request is never charged.
RSpec.describe "Course registration that waits for approval", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:course) { create(:production, organization: org, name: "Burlesque Workshop", production_type: "course") }
  let!(:run) { create(:course_offering, production: course, title: "Burlesque Workshop", price_cents: 10_000, capacity: 2, status: "open") }
  let!(:first_class) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: Time.zone.local(2027, 3, 7, 18, 0)) }
  let(:student) { create(:user, password: password) }
  let!(:person) { create(:person, user: student, email: student.email_address, name: "Fox Mulder") }

  before do
    travel_to Time.zone.local(2027, 2, 1, 12, 0)
    create(:organization_role, :manager, user: owner, organization: org)
    TicketTaxSetting.save!(org, kind: "courses", name: "Sales tax", percent: "8", mode: "added")
    CourseSetup.ensure!(course).update!(approval_required: true)
  end

  def doc = Nokogiri::HTML(response.body)

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  # The student requests a seat and saves a card.
  def request_spot
    sign_in(student)
    post my_course_checkout_path(code: run.short_code)
    registration = run.course_registrations.order(:id).last
    travel 5.seconds
    allow(Stripe::Customer).to receive(:create).and_return(Stripe::Customer.construct_from(id: "cus_1"))
    allow(Stripe::SetupIntent).to receive(:create).and_return(Stripe::SetupIntent.construct_from(id: "seti_1", status: "requires_payment_method", client_secret: "seti_1_secret"))
    post my_course_checkout_pay_path(code: run.short_code, token: registration.token), as: :json
    expect(response.parsed_body["client_secret"]).to eq("seti_1_secret")
    allow(Stripe::SetupIntent).to receive(:retrieve).with("seti_1").and_return(Stripe::SetupIntent.construct_from(id: "seti_1", status: "succeeded", payment_method: "pm_1"))
    get my_course_checkout_done_path(code: run.short_code, token: registration.token)
    registration.reload
  end

  it "saves the student's card, holds the seat, and charges nothing until the request is approved" do
    sign_in(student)
    get my_course_show_path(code: run.short_code)
    expect(response.body).to include("Request a seat · $112.05")
    expect(doc.at_css("[data-approval-note]").text.squish).to eq("Stars & Garters approves each registration. Your card is saved when you request a seat, and charged only if you're approved.")

    post my_course_checkout_path(code: run.short_code)
    registration = run.course_registrations.order(:id).last
    get my_course_checkout_show_path(code: run.short_code, token: registration.token)
    expect(doc.at_css("h1").text).to eq("Request a seat")
    expect(doc.at_css("[data-request-note]").text.squish).to include("Your card is saved now and charged $112.05 only if your request is approved.")
    expect(doc.at_css("form[data-controller='checkout']")["data-checkout-save-card-value"]).to eq("true")

    expect(Stripe::PaymentIntent).not_to receive(:create)
    expect { registration = request_spot }.to have_enqueued_mail(CourseRegistrationMailer, :requested)
    expect(registration).to be_requested
    expect([ registration.stripe_customer_id, registration.stripe_payment_method_id, registration.paid_at ]).to eq([ "cus_1", "pm_1", nil ])
    expect(run.reload.spots_remaining).to eq(1)
    expect(response).to redirect_to(my_course_checkout_requested_path(code: run.short_code, token: registration.token))
    follow_redirect!
    expect(doc.at_css("[data-request-state='requested']").text.squish).to include("your seat is held while it decides", "It is charged $112.05 only if your request is approved.")

    get my_course_show_path(code: run.short_code)
    expect(doc.at_css("[data-request-waiting]").text.squish).to include("Your request is in.")
    post my_course_checkout_path(code: run.short_code)
    expect(flash[:alert]).to eq("You've already requested a seat in this course.")
  end

  it "charges the saved card and registers the student when the team approves" do
    registration = request_spot
    sign_in(owner)
    get manage_course_offering_path(run)
    expect(doc.at_css("[data-run-sections]").text.squish).to include("To approve 1")
    get manage_course_offering_approvals_path(run)
    box = doc.at_css("[data-run-approvals]")
    expect(box.text.squish).to include("To approve", "Fox Mulder", "$112.05", "Approve and charge $112.05", "Decline")
    expect(response.body).not_to include("turbo_confirm", "data-turbo-confirm")

    paid = Stripe::PaymentIntent.construct_from(id: "pi_1", status: "succeeded", latest_charge: "ch_1")
    expect(Stripe::PaymentIntent).to receive(:create)
      .with(hash_including(amount: 11_205, customer: "cus_1", payment_method: "pm_1", off_session: true, confirm: true), anything).and_return(paid)
    allow(Stripe::Charge).to receive(:retrieve).with("ch_1").and_return(Stripe::Charge.construct_from(id: "ch_1", balance_transaction: "txn_1"))
    allow(Stripe::BalanceTransaction).to receive(:retrieve).with("txn_1").and_return(Stripe::BalanceTransaction.construct_from(id: "txn_1", fee: 343))

    expect { post manage_course_registration_approve_path(registration) }.to have_enqueued_job(CourseRegistrationConfirmationJob)
    expect(flash[:notice]).to eq("Fox Mulder is registered. Their card was charged $112.05.")
    registration.reload
    expect(registration).to be_confirmed
    expect([ registration.stripe_payment_intent_id, registration.decided_by, registration.approved_at.present? ]).to eq([ "pi_1", owner, true ])
    get manage_course_offering_path(run)
    expect(doc.at_css("[data-run-approvals]")).to be_nil
  end

  it "charges nothing and frees the seat when the team declines, and the student can request again" do
    registration = request_spot
    sign_in(owner)
    expect(Stripe::PaymentIntent).not_to receive(:create)
    expect(Stripe::PaymentMethod).to receive(:detach).with("pm_1")
    expect { post manage_course_registration_decline_path(registration) }.to have_enqueued_mail(CourseRegistrationMailer, :declined)
    expect(flash[:notice]).to eq("Fox Mulder's request was declined. Nothing was charged, and they've been emailed.")
    expect(registration.reload).to be_declined
    expect(run.reload.spots_remaining).to eq(2)

    sign_in(student)
    get my_course_checkout_requested_path(code: run.short_code, token: registration.token)
    expect(doc.at_css("[data-request-state='declined']").text.squish).to include("wasn't able to approve your request for a seat. Nothing was charged.")
    post my_course_checkout_path(code: run.short_code)
    expect(run.course_registrations.pending.count).to eq(1)
  end

  it "holds the seat and emails a link to pay when the saved card can't be charged" do
    registration = request_spot
    sign_in(owner)
    allow(Stripe::PaymentIntent).to receive(:create).and_raise(Stripe::CardError.new("Your card was declined.", nil, code: "card_declined"))
    expect { post manage_course_registration_approve_path(registration) }.to have_enqueued_mail(CourseRegistrationMailer, :approved_pay)
    expect(flash[:notice]).to eq("Fox Mulder is approved, but their saved card couldn't be charged. Their seat is held for 3 days, and they've been emailed a link to pay.")
    registration.reload
    expect(registration).to be_pending
    expect(registration.expires_at).to be_within(1.minute).of(3.days.from_now)
    expect(run.reload.spots_remaining).to eq(1)

    sign_in(student)
    get my_course_checkout_show_path(code: run.short_code, token: registration.token)
    expect(doc.at_css("h1").text).to eq("Checkout")
    expect(doc.at_css("form[data-controller='checkout']")["data-checkout-save-card-value"]).to eq("false")
  end

  it "saves cards only, and leaves the request waiting while a payment is still going through" do
    sign_in(student)
    post my_course_checkout_path(code: run.short_code)
    registration = run.course_registrations.order(:id).last
    travel 5.seconds
    allow(Stripe::Customer).to receive(:create).and_return(Stripe::Customer.construct_from(id: "cus_1"))
    expect(Stripe::SetupIntent).to receive(:create).with(hash_including(allowed_payment_method_types: [ "card" ], usage: "off_session"), anything)
      .and_return(Stripe::SetupIntent.construct_from(id: "seti_1", status: "requires_payment_method", client_secret: "seti_1_secret"))
    post my_course_checkout_pay_path(code: run.short_code, token: registration.token), as: :json
    allow(Stripe::SetupIntent).to receive(:retrieve).with("seti_1").and_return(Stripe::SetupIntent.construct_from(id: "seti_1", status: "succeeded", payment_method: "pm_1"))
    get my_course_checkout_done_path(code: run.short_code, token: registration.token)

    sign_in(owner)
    expect(Stripe::PaymentIntent).to receive(:create).with(hash_including(allowed_payment_method_types: [ "card" ], statement_descriptor_suffix: "STARS GARTE"), anything)
      .and_return(Stripe::PaymentIntent.construct_from(id: "pi_1", status: "processing"))
    expect { post manage_course_registration_approve_path(registration) }.not_to have_enqueued_mail(CourseRegistrationMailer, :approved_pay)
    expect(flash[:notice]).to eq("Fox Mulder is approved. Their payment is still going through, and they are registered as soon as it clears.")
    registration.reload
    expect(registration).to be_requested
    expect(registration.stripe_payment_intent_id).to eq("pi_1")
  end

  it "takes the request when the card was saved on a try that never came back" do
    sign_in(student)
    post my_course_checkout_path(code: run.short_code)
    registration = run.course_registrations.order(:id).last
    travel 5.seconds
    registration.update!(stripe_customer_id: "cus_1", stripe_setup_intent_id: "seti_1")
    allow(Stripe::SetupIntent).to receive(:retrieve).with("seti_1").and_return(Stripe::SetupIntent.construct_from(id: "seti_1", status: "succeeded", payment_method: "pm_1"))
    expect(Stripe::SetupIntent).not_to receive(:create)
    post my_course_checkout_pay_path(code: run.short_code, token: registration.token), as: :json
    expect(response.parsed_body["redirect"]).to eq(my_course_checkout_requested_path(code: run.short_code, token: registration.token))
    registration.reload
    expect(registration).to be_requested
    expect(registration.stripe_payment_method_id).to eq("pm_1")
  end

  it "refuses a request whose hold ran out after the last seat was taken" do
    run.update!(capacity: 1)
    sign_in(student)
    post my_course_checkout_path(code: run.short_code)
    registration = run.course_registrations.order(:id).last
    registration.update!(stripe_customer_id: "cus_1", stripe_setup_intent_id: "seti_1", expires_at: 1.minute.ago)
    create(:course_registration, course_offering: run, person: create(:person), status: "requested", requested_at: Time.current)
    allow(Stripe::SetupIntent).to receive(:retrieve).with("seti_1").and_return(Stripe::SetupIntent.construct_from(id: "seti_1", status: "succeeded", payment_method: "pm_1"))
    get my_course_checkout_done_path(code: run.short_code, token: registration.token)
    expect(flash[:alert]).to eq("Your hold on your seat ran out, and the last seat was taken. Nothing was charged.")
    expect(registration.reload).to be_pending
  end

  it "ends the requests still waiting when the run is cancelled, and approves nobody after" do
    registration = request_spot
    run.update!(status: :cancelled, cancelled_at: Time.current, cancellation_notify_registrants: false)
    sign_in(owner)
    expect(Stripe::PaymentIntent).not_to receive(:create)
    post manage_course_registration_approve_path(registration)
    expect(flash[:alert]).to eq("This run was cancelled, so nobody can be approved for it.")

    expect(Stripe::PaymentMethod).to receive(:detach).with("pm_1")
    CourseCancellationJob.perform_now(run.id)
    expect(registration.reload).to be_cancelled
    expect(CourseApproval.waiting(run)).to be_empty
  end

  it "takes a request with no card for a course that costs nothing" do
    run.update!(price_cents: 0)
    sign_in(student)
    post my_course_checkout_path(code: run.short_code)
    registration = run.course_registrations.order(:id).last
    travel 5.seconds
    expect(Stripe::SetupIntent).not_to receive(:create)
    post my_course_checkout_pay_path(code: run.short_code, token: registration.token), as: :json
    expect(response.parsed_body["redirect"]).to eq(my_course_checkout_requested_path(code: run.short_code, token: registration.token))
    expect(registration.reload).to be_requested

    sign_in(owner)
    post manage_course_registration_approve_path(registration)
    expect(flash[:notice]).to eq("Fox Mulder is registered.")
    expect(registration.reload).to be_confirmed
  end

  it "is chosen in the set-up steps for a new course" do
    original = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    sign_in(owner)
    Rails.cache.write("course_offering_wizard:#{owner.id}:#{org.id}", {
      title: "Chair Dance", price_cents: 5_000, currency: "usd", registration_mode: "auto", is_online: true,
      session_rules: [ { type: "single", datetime: Time.zone.local(2027, 4, 4, 18, 0).iso8601, duration_minutes: 120 } ]
    }, expires_in: 1.hour)
    get manage_course_wizard_details_path
    expect(doc.at_css("[data-wizard-approval]").text.squish).to include("Approve each registration before the student is charged")
    post manage_course_wizard_details_path, params: { approval_required: "1", listed_in_directory: "1" }
    get manage_course_wizard_review_path
    expect(doc.at_css("[data-review-approval]").text.squish).to include("Each registration waits for your approval")
    post manage_course_wizard_create_path
    made = org.productions.courses.find_by!(name: "Chair Dance")
    expect(made.course_offerings.sole).to be_approval_required
  ensure
    Rails.cache = original
  end

  it "turns approval on and off on the course's page, and leaves another organization's request alone" do
    sign_in(owner)
    patch manage_course_setup_path(course), params: { card: "approval", approval_required: "0" }
    expect(flash[:notice]).to eq("Saved. Students register and pay for Burlesque Workshop straight away.")
    expect(run.reload).not_to be_approval_required
    patch manage_course_setup_path(course), params: { card: "approval", approval_required: "1" }
    expect(flash[:notice]).to eq("Saved. Each registration for Burlesque Workshop waits for your approval, and the student is charged only then.")
    expect(response).to redirect_to(manage_course_setup_path(course, section: "approval"))
    get manage_course_setup_path(course, section: "approval")
    expect(doc.at_css("[data-settings-card='course-approval']").text.squish).to include("Approve each registration before the student is charged")

    other = create(:production, organization: create(:organization), production_type: "course")
    theirs = create(:course_registration, course_offering: create(:course_offering, production: other), status: "requested", amount_cents: 5_000)
    post manage_course_registration_approve_path(theirs)
    expect(response).to have_http_status(:not_found)
    expect(theirs.reload).to be_requested
  end
end
