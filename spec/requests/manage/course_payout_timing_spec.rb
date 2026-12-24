# frozen_string_literal: true

require "rails_helper"

# When a run is paid out (CoursePayoutTiming; Tim, 2026-12-24): the course
# chooses, a run with more than one session can have its own, and the run's
# Money and the Courses page show what the sessions so far have earned.
RSpec.describe "When a course run is paid out", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, production_type: "course", name: "Card Magic") }
  let!(:run) { create(:course_offering, production: production, price_cents: 10_000, status: "open") }
  let(:start) { 1.week.from_now.change(hour: 18) }
  let!(:sessions) do
    4.times.map { |i| create(:show, production: production, course_offering_id: run.id, date_and_time: start + i.weeks, duration_minutes: 60) }
  end
  let(:dan) { create(:person, name: "Dan Example") }

  before do
    create(:course_registration, course_offering: run, amount_cents: 10_000, cocoscout_fee_cents: 0, status: "confirmed", paid_at: Time.current, registered_at: Time.current)
    run.course_offering_instructors.create!(person: dan, payout_type: "percentage", payout_percentage: 50)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  it "is chosen in the course's settings" do
    get manage_course_setup_path(production, section: "payouts")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("After each session", "When the run is over")
    expect(response.body).to match(/id="course_payout_timing_each_session"[^>]*checked/)

    patch manage_course_setup_path(production), params: { card: "payouts", payout_timing: "run_end" }
    expect(CourseSetup.find_by(production_id: production.id).payout_timing).to eq("run_end")
    expect(CoursePayoutTiming.each_session?(run.reload)).to be(false)
  end

  it "can be the run's own" do
    create(:course_offering, production: production, price_cents: 10_000, status: "open") # another run, so this one can differ
    get manage_edit_course_offering_path(run, tab: 3)
    expect(response.body).to include('data-run-card="payouts"')

    patch manage_course_offering_path(run), params: { tab: 3, course_offering: { own_payout_timing: "1", payout_timing: "run_end" } }
    expect(run.reload.payout_timing).to eq("run_end")
    expect(CourseSetup.find_by(production_id: production.id).payout_timing).to eq("each_session")

    patch manage_course_offering_path(run), params: { tab: 3, course_offering: { own_payout_timing: "0" } }
    expect(run.reload.payout_timing).to be_nil
  end

  it "offers no choice on a run with one session" do
    sessions.last(3).each(&:destroy)
    get manage_edit_course_offering_path(run, tab: 3)
    expect(response.body).not_to include('data-run-card="payouts"')
  end

  it "shows what the sessions so far have earned on the run's Money" do
    travel_to(start + 2.hours) do
      get manage_course_money_path(run)
      expect(response.body).to include("Earned so far", "Earned by 1 of 4 sessions, after fees")
      expect(response.body).to match(/data-this-payout>\$25\.00</)
      expect(run.reload.course_offering_payout.line_items.sum(:amount_cents)).to eq(1250)
    end
  end

  it "lists the run as awaiting payout once a session has ended, and not before" do
    get manage_course_offerings_path
    expect(response.body).not_to include("Runs awaiting payout")

    travel_to(start + 2.hours) do
      get manage_course_offerings_path
      expect(response.body).to include("Runs awaiting payout", "$25.00 to pay out for the sessions so far")
    end
  end

  it "waits for the last session when the run is paid out when it is over" do
    CourseSetup.ensure!(production).update!(payout_timing: "run_end")
    travel_to(start + 2.hours) do
      get manage_course_money_path(run)
      expect(response.body).to include("This run is paid out when it is over, after its last session on")
      expect(response.body).not_to include("Add to the payout run")
      post manage_course_money_add_to_run_path(run)
      expect(flash[:alert]).to eq("This run is paid out when it is over.")
      get manage_course_offerings_path
      expect(response.body).not_to include("Runs awaiting payout")
    end
  end
end
