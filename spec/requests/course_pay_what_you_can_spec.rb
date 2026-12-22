# frozen_string_literal: true

require "rails_helper"

# Pay what you can for courses (Tim, 2026-12-19): a course chooses its way,
# a run with its own prices can choose the other, and each student chooses
# what they pay for the course, at or above the minimum. All in, the amount
# holds the fees and the tax unless the student covers the fees; there are
# no price periods while a course is Pay what you can.
RSpec.describe "Pay what you can for courses" do
  let(:org) { create(:organization, name: "Lakeview Repertory").tap { |o| o.update!(course_pwyc_enabled: true) } }
  let(:production) { create(:production, organization: org, name: "Improv 101", production_type: "course") }
  let!(:setup) { CourseSetup.create!(production: production, price_cents: 4_000, capacity: 12) }
  let!(:offering) { create(:course_offering, production: production, title: "Improv 101", price_cents: 4_000, capacity: 12) }
  let(:user) { create(:user) }
  let!(:person) { create(:person, user: user, email: "fox@example.com", name: "Fox Mulder") }

  before { setup.update!(pricing: "pay_what_you_can") }

  it "copies the course's way to its runs, and drops price periods" do
    CoursePricePeriod.create!(production: production, name: "Early bird", price_cents: 3_000, ends_days_before: 14)
    expect(offering.reload.pricing).to eq("pay_what_you_can")
    expect(offering.current_price).to have_attributes(price_cents: 4_000, period: nil)
  end

  # Tim, 2026-12-21: a run priced Pay what you can through a contract, with
  # Courses settings never allowing it, offered $10, $20, and $30 when the
  # box office's amounts were $5, $10, $20, and $30.
  it "offers the box office's amounts while Courses settings don't allow Pay what you can" do
    TicketingProfile.for(org).update!(enabled: true, pwyc_enabled: true, pwyc_amounts: [ 500, 1_000, 2_000, 3_000 ], pwyc_another_amount: false)
    setup.update!(price_cents: 100)
    expect(PricingOptions.for_course(offering.reload)).to have_attributes(offered: [ 1_000, 2_000, 3_000 ], another_amount?: true)

    org.update!(course_pwyc_enabled: false)
    expect(PricingOptions.for_course(offering.reload)).to have_attributes(offered: [ 500, 1_000, 2_000, 3_000 ], another_amount?: false)
    expect(PricingOptions.course_amounts_from(org)).to eq([ "your box office's", "/manage/ticketing/settings/tax" ])

    # A course's own amounts still come first.
    setup.update!(pwyc_amounts: [ 700 ])
    expect(PricingOptions.for_course(offering.reload).offered).to eq([ 700 ])
  end

  it "holds the registration at the amount chosen, the fees and the tax inside it" do
    TicketTaxSetting.save!(org, kind: "courses", name: "Sales tax", percent: "8", mode: "added")
    registration = CourseCheckout.start!(offering: offering.reload, user: user, amount_cents: 5_400)
    expect(registration).to have_attributes(pwyc_chosen: true, amount_cents: 5_000, tax_cents: 400, buyer_fee_cents: 0)
    expect(registration.total_cents).to eq(5_400)
    expect(registration.pwyc_state).to eq(:fees)

    CourseCheckout.choose_fees!(registration, true)
    expect(registration.reload.total_cents).to be > 5_400
    expect(registration.pwyc_amount_cents).to eq(5_400)
    expect(registration.pwyc_state).to eq(:ready)
  end

  it "holds at the minimum until the student chooses, and refuses less" do
    registration = CourseCheckout.start!(offering: offering.reload, user: user)
    expect(registration.pwyc_state).to eq(:choose)
    expect { CourseCheckout.choose_amount!(registration, 3_000) }.to raise_error(CourseCheckout::Error, "Enter an amount of at least $40.00.")
    CourseCheckout.choose_amount!(registration, 6_000)
    expect(registration.reload.total_cents).to eq(6_000)
  end

  it "keeps a minimum of a dollar or more" do
    setup.price_cents = 50
    expect(setup).not_to be_valid
    expect(setup.errors.full_messages).to eq([ "Enter a minimum amount of at least $1.00, or turn off the minimum." ])
  end
end

RSpec.describe "Pay what you can for courses, as a student sees it", type: :request do
  let(:password) { "Password123!" }
  let(:org) { create(:organization, name: "Lakeview Repertory").tap { |o| o.update!(course_pwyc_enabled: true) } }
  let(:production) { create(:production, organization: org, name: "Improv 101", production_type: "course") }
  let!(:setup) { CourseSetup.create!(production: production, price_cents: 4_000, capacity: 12, pricing: "pay_what_you_can") }
  let!(:offering) { create(:course_offering, production: production, title: "Improv 101", price_cents: 4_000, capacity: 12, status: "open", pricing: "pay_what_you_can") }
  let(:user) { create(:user, password: password) }
  let!(:person) { create(:person, user: user, email: "fox@example.com", name: "Fox Mulder") }

  before { post handle_signin_path, params: { email_address: user.email_address, password: password } }

  def show_path(registration) = my_course_checkout_show_path(code: offering.short_code, token: registration.token)

  # Tim, 2026-12-21: "I don't want that 'from $1'. That suggests people should
  # pay $1." He was shown it twice: this page was missed the first time.
  it "never names the minimum on the course's own pages, only at checkout" do
    [ my_course_show_path(code: offering.short_code), course_page_path(key: production.public_key), my_courses_directory_path ].each do |path|
      get path
      expect(response).to have_http_status(:ok), path
      text = Nokogiri::HTML(response.body).text.squish
      expect(text).to include("Pay what you can"), path unless path == my_courses_directory_path
      expect(text).not_to match(/from \$40|\$40\.00 or more|Any amount/i), path
    end
  end

  it "asks what they would like to pay, then about the fees, before the payment" do
    registration = CourseCheckout.start!(offering: offering, user: user)
    get show_path(registration)
    box = Nokogiri::HTML(response.body).at_css("[data-course-pwyc]")
    # The minimum is only ever the error for an amount under it (Tim, 2026-12-22).
    expect(box.text.squish).to include("What would you like to pay for this course?", "Another amount")
    expect(box.text).not_to match(/minimum|\$40/i)
    expect(response.body).not_to include("data-checkout-target=\"submit\"")

    post my_course_checkout_amount_path(code: offering.short_code, token: registration.token), params: { pwyc_other: "30" }
    expect(flash[:alert]).to eq("Enter an amount of at least $40.00.")

    travel 5.seconds do
      post my_course_checkout_pay_path(code: offering.short_code, token: registration.token), as: :json
    end
    expect(response.parsed_body["error"]).to eq("Choose what you would like to pay first.")

    post my_course_checkout_amount_path(code: offering.short_code, token: registration.token), params: { pwyc_other: "50" }
    get show_path(registration)
    expect(response.body).to include("You chose $50.00 for this course.", "Would you like to cover the fees?", "Pay $50.00")

    post my_course_checkout_amount_path(code: offering.short_code, token: registration.token), params: { covered: "0" }
    get show_path(registration)
    expect(response.body).to include("data-checkout-target=\"submit\"", "Course fee, pay what you can")
    expect(registration.reload.total_cents).to eq(5_000)

    # A way back (Tim, 2026-12-22): the amount stays on the page with "Change amount".
    chosen = Nokogiri::HTML(response.body).at_css("[data-course-pwyc]")
    expect(chosen.text.squish).to include("You chose $50.00 for this course.", "Change amount")
    get chosen.at_css("a")["href"]
    expect(Nokogiri::HTML(response.body).at_css("[data-course-pwyc]").text.squish).to include("What would you like to pay for this course?", "Another amount")
    expect(response.body).not_to include("data-checkout-target=\"submit\"")
  end
end

RSpec.describe "Pay what you can for courses, as the organization sets it", type: :request do
  let(:owner) { create(:user, password: "Password123!") }
  let(:org) { create(:organization, name: "Lakeview Repertory", owner: owner) }
  let(:production) { create(:production, organization: org, name: "Improv 101", production_type: "course") }
  let!(:offering) { create(:course_offering, production: production, title: "Improv 101", price_cents: 18_000, capacity: 12, status: "open") }
  let!(:first_class) { create(:show, production: production, course_offering: offering, event_type: "class", date_and_time: 3.weeks.from_now.change(hour: 19)) }

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    CourseSetup.ensure!(production)
    post handle_signin_path, params: { email_address: owner.email_address, password: "Password123!" }
  end

  it "allows it in Courses settings, then the course chooses it, and its runs and periods follow" do
    CoursePricePeriod.create!(production: production, name: "Early bird", price_cents: 15_000, ends_days_before: 28)
    patch manage_course_setup_path(production), params: { card: "price", pricing: "pay_what_you_can", minimum_on: "1", minimum: "40" }
    expect(flash[:alert]).to eq("Your Courses settings don't allow Pay what you can. Switch it on in Courses settings, Fees.")

    patch manage_course_settings_pricing_path, params: { course_pwyc_enabled: "1", course: { pwyc_amounts: [ "60", "120", "200", "" ], pwyc_another_amount: "1" } }
    expect(flash[:notice]).to eq("Saved. Courses and runs can choose Pay what you can, from $60, $120, and $200, or another amount.")

    get manage_course_settings_section_path(section: "fees")
    expect(response.body).to include("How courses can be priced")

    patch manage_course_setup_path(production), params: { card: "price", pricing: "pay_what_you_can", minimum_on: "1", minimum: "0.50" }
    expect(flash[:alert]).to eq("Enter a minimum amount of at least $1.00, or turn off the minimum.")
    patch manage_course_setup_path(production), params: { card: "price", pricing: "pay_what_you_can", minimum_on: "1", minimum: "40" }
    expect(flash[:notice]).to eq("Saved. Improv 101 is Pay what you can, from $40.00.")
    expect(offering.reload).to have_attributes(pricing: "pay_what_you_can", price_cents: 4_000)

    get manage_course_setup_path(production, section: "price")
    expect(response.body).to include("How it's priced", "Require a minimum amount")
    get manage_course_setup_path(production, section: "periods")
    expect(response.body).to include("Prices by period don't apply while this course is Pay what you can.", "is kept and comes back")

    get course_page_path(key: production.public_key)
    expect(Nokogiri::HTML(response.body).at_css("[data-price-now]").text.squish).to eq("Pay what you can")

    patch manage_course_settings_pricing_path, params: { course_pwyc_enabled: "0" }
    # Refused, with a window that names what uses it.
    follow_redirect!
    window = Nokogiri::HTML(response.body).at_css("#pwyc-in-use")
    expect(window.text.squish).to include("Change these courses and runs to a fixed price first. Pay what you can can't be switched off while they use it.")
    expect(window.css("[data-pwyc-in-use] li").map { |li| li.text.squish }).to eq([ "Improv 101" ])
    expect(production.organization.reload.course_pwyc_enabled?).to be(true)

    patch manage_course_setup_path(production), params: { card: "price", pricing: "fixed", price_dollars: "180" }
    expect(offering.reload).to have_attributes(pricing: "fixed", price_cents: 18_000)
  end

  it "lets a run with its own prices choose Pay what you can, and go back to the course's" do
    org.update!(course_pwyc_enabled: true)
    create(:course_offering, production: production, title: "Improv 101, summer", price_cents: 18_000, capacity: 12, status: "open")
    patch manage_course_offering_path(offering), params: { tab: "3", course_offering: { own_prices: "1", pricing: "pay_what_you_can", minimum_on: "1", minimum: "25",
                                                                                         own_pwyc_amounts: "1", pwyc: { pwyc_amounts: [ "25", "50" ], pwyc_another_amount: "0" } } }
    expect(offering.reload).to have_attributes(own_prices: true, pricing: "pay_what_you_can", price_cents: 2_500, pwyc_amounts: [ 2_500, 5_000 ], pwyc_another_amount: false)
    expect(PricingOptions.for_course(offering).offered).to eq([ 2_500, 5_000 ])
    expect(production.course_setup.reload.pricing).to eq("fixed")

    patch manage_course_offering_path(offering), params: { tab: "3", course_offering: { own_prices: "0" } }
    expect(offering.reload).to have_attributes(own_prices: false, pricing: "fixed", price_cents: 18_000, pwyc_amounts: nil)
  end

  it "adds a student by hand at what they paid" do
    org.update!(course_pwyc_enabled: true)
    production.course_setup.update!(pricing: "pay_what_you_can", price_cents: 4_000)
    post manage_course_offering_students_path(offering.reload), params: { name: "Dana Scully", email: "dana@example.com", paid_via: "cash", amount: "30" }
    expect(response.body).to include("Enter an amount of at least $40.00.")
    post manage_course_offering_students_path(offering), params: { name: "Dana Scully", email: "dana@example.com", paid_via: "cash", amount: "45" }
    registration = offering.course_registrations.confirmed.sole
    expect(registration.amount_cents + registration.tax_cents).to eq(4_500)
    expect(registration).to be_pay_what_you_can
  end
end
