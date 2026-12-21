# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Manage::CourseOfferingPayouts", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, production_type: "course") }
  let!(:offering) { create(:course_offering, production: production, price_cents: 4000) }
  let!(:registration) { create(:course_registration, course_offering: offering, amount_cents: 4000, status: "confirmed") }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def make_payable(record)
    record.update!(stripe_account_id: "acct_#{record.class.name.downcase}_#{record.id}", payouts_enabled: true)
    record
  end

  it "sends the old Payout page to the run's Money, which names who is paid and adds them to the payout run" do
    make_payable(org)
    get manage_course_offering_payout_path(offering)
    expect(response).to redirect_to(manage_course_money_path(offering))

    get manage_course_money_path(offering)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("What came in", "Who is paid", "Paying it")
    expect(response.body).not_to include("Mark Paid", "Venmo")
  end

  # Courses aren't Pro: an organization without Pro has no balance, so its
  # share rides the run. (A Pro one keeps it in its CocoScout balance.)
  it "adds the organization's share to the payout run (the one rail)" do
    org.update!(comped_indefinitely: false)
    make_payable(org)
    get manage_course_money_path(offering) # sets up the payout, as the page does

    expect {
      post manage_course_money_add_to_run_path(offering)
    }.to change { PayoutBatch.of_kind("payout").count }.by(1)

    run = PayoutBatch.of_kind("payout").last
    expect(run.items.find_by(payee: org)).to be_present
    expect(response).to redirect_to(manage_course_money_path(offering))
  end

  it "sets up the payout on the first visit to Money, and uses it on later visits" do
    expect(offering.course_offering_payout).to be_nil

    expect {
      get manage_course_money_path(offering)
    }.to change { offering.reload.course_offering_payout.present? }.from(false).to(true)
    expect(response).to have_http_status(:ok)
    payout_id = offering.reload.course_offering_payout.id

    expect { get manage_course_money_path(offering) }.not_to change(CourseOfferingPayout, :count)
    expect(offering.reload.course_offering_payout.id).to eq(payout_id)
  end
end
