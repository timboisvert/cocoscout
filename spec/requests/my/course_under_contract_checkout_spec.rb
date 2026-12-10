# frozen_string_literal: true

require "rails_helper"

# A run that was already open when 1.5 arrived, shaped like the one Tim asked
# about on 2026-12-10 (Card Magic for Beginners, contract 113): a course under
# a 50/50 contract, $45 with an early bird price of $39 through January 3,
# twelve seats, one session on January 17. Fees are added on top for the
# student (the organization's setting), and the contractor's half is worked
# out on everything the organization kept, whichever fee model a
# registration was taken under.
RSpec.describe "Checkout for a course under contract that was already open", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters", course_fee_mode: "buyer") }
  let(:dan) { create(:person, name: "Dan Feltey") }
  let(:contractor) { create(:contractor, organization: org, person: dan, name: "Dan Feltey") }
  let(:course) { create(:production, organization: org, name: "Card Magic for Beginners", production_type: "course") }
  let(:contract) do
    create(:contract, :active, organization: org, production: course, contractor: contractor, contractor_name: "Dan Feltey",
                               draft_data: { "payment_structure" => "revenue_share",
                                             "payment_config" => { "revenue_our_share" => 50, "revenue_their_share" => 50, "revenue_settlement" => "per_event" } })
  end
  let!(:run) do
    create(:course_offering, production: course, contract: contract, title: "Card Magic for Beginners", status: "open",
                             price_cents: 4_500, capacity: 12, instructor_name: "Dan Feltey")
  end
  let!(:session_show) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: Time.zone.local(2027, 1, 17, 13, 0)) }
  let(:password) { "Password123!" }

  before do
    CoursePricePeriod.create!(production: course, name: "Early bird", price_cents: 3_900, ends_on: Date.new(2027, 1, 3))
    CourseOfferingInstructor.create!(course_offering: run, person: dan, position: 0)
  end

  def register(name, total:)
    user = create(:user, password: password)
    create(:person, user: user, email: user.email_address, name: name)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    post my_course_checkout_path(code: run.short_code)
    registration = run.course_registrations.order(:id).last
    follow_redirect!
    page = response.body
    travel 5.seconds

    id = "pi_#{registration.id}"
    intent = Stripe::PaymentIntent.construct_from(id: id, amount: total, status: "requires_payment_method", client_secret: "#{id}_secret", latest_charge: nil)
    expect(Stripe::PaymentIntent).to receive(:create).with(hash_including(amount: total), anything).and_return(intent)
    post my_course_checkout_pay_path(code: run.short_code, token: registration.token), as: :json
    expect(response.parsed_body["client_secret"]).to eq("#{id}_secret")

    paid = Stripe::PaymentIntent.construct_from(id: id, amount: total, status: "succeeded", latest_charge: "ch_#{registration.id}")
    allow(Stripe::PaymentIntent).to receive(:retrieve).with(id).and_return(paid)
    allow(Stripe::Charge).to receive(:retrieve).and_return(Stripe::Charge.construct_from(id: "ch_#{registration.id}", balance_transaction: "txn_1"))
    allow(Stripe::BalanceTransaction).to receive(:retrieve).and_return(Stripe::BalanceTransaction.construct_from(id: "txn_1", fee: total - registration.amount_cents - 50))
    get my_course_checkout_done_path(code: run.short_code, token: registration.token)
    expect(response).to redirect_to(my_course_success_path(code: run.short_code, token: registration.token))
    get signout_path
    [ registration.reload, page ]
  end

  it "charges the price of the day with the fees on top, and the contractor's half is on the whole price" do
    travel_to Time.zone.local(2026, 12, 12, 12, 0)
    # One registration from before 1.5: $39.00 with nothing on top, and the 10% it was charged then.
    before_it = create(:person, name: "Earlier Student")
    run.course_registrations.create!(person: before_it, status: "confirmed", registered_at: 2.days.ago, amount_cents: 3_900, currency: "usd",
                                     cocoscout_fee_cents: 390, buyer_fee_cents: 0, platform_fee_cents: 0, processing_cents: 0)

    early, page = register("Early Bird", total: 4_099)
    expect(page).to include("Card Magic for Beginners", "$39.00", "Fees", "$1.99", "Pay $40.99")
    expect(early).to have_attributes(status: "confirmed", amount_cents: 3_900, price_name: "Early bird", fee_mode: "buyer",
                                     platform_fee_cents: 50, processing_cents: 149, buyer_fee_cents: 199, cocoscout_fee_cents: 0)

    travel_to Time.zone.local(2027, 1, 4, 9, 0)
    full, page = register("After The Deadline", total: 4_717)
    expect(page).to include("$45.00", "$2.17", "Pay $47.17")
    expect(full).to have_attributes(status: "confirmed", amount_cents: 4_500, fee_mode: "buyer", buyer_fee_cents: 217, cocoscout_fee_cents: 0)

    expect(run.reload.spots_remaining).to eq(9)
    result = CoursePayoutCalculator.new(run).send(:compute)
    # $39.00 less its 10%, then $39.00 and $45.00 whole.
    expect(result).to include(total_revenue_cents: 12_300, platform_fee_cents: 390, net_revenue_cents: 11_910, total_payout_cents: 5_955)
    expect(result[:line_items].sole).to include(payee_type: "Person", payee_id: dan.id, amount_cents: 5_955, label: "Dan Feltey")
  end
end
