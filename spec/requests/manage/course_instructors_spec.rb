# frozen_string_literal: true

require "rails_helper"

# Instructors at three levels (CourseInstructors): the course's, a run's
# own, and one date's own, with what that date pays on the run's payout.
RSpec.describe "Course instructors by level (manage)", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, name: "Stars & Garters", owner: owner) }
  let(:course) { create(:production, organization: org, name: "Burlesque Workshop", production_type: "course") }
  let(:run) { create(:course_offering, production: course, title: "Burlesque Workshop", price_cents: 20_000, capacity: 20) }
  let!(:week_one) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: Time.zone.local(2027, 3, 7, 18, 0)) }
  let!(:week_three) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: Time.zone.local(2027, 3, 21, 18, 0)) }
  let(:harlem) { create(:person, name: "Harlem Knight") }
  let(:dee) { create(:person, name: "Dee Lovely") }
  let(:role) { course.roles.find_by!(name: "Instructor") }

  before do
    travel_to Time.zone.local(2027, 2, 1, 12, 0)
    create(:organization_role, :manager, user: owner, organization: org)
    org.people << harlem
    org.people << dee
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    run
  end

  def doc = Nokogiri::HTML(response.body)

  def teaching(show) = ShowPersonRoleAssignment.where(show: show, role: role).map { |a| a.assignable.name }.sort

  it "sets the course's instructors and their pay, and every run without its own takes them" do
    post manage_course_instructors_path(course), params: { person_id: harlem.id }
    expect(flash[:notice]).to eq("Harlem Knight teaches Burlesque Workshop. Every run that uses the course's instructors has them now.")
    patch manage_course_instructor_path(course, person_id: harlem.id), params: { payout_type: "percentage", payout_value: "60" }
    expect(flash[:notice]).to eq("Saved. Harlem Knight: 60% of what a run takes in, after fees.")

    row = run.reload.course_offering_instructors.sole
    expect([ row.person, row.payout_type, row.payout_percentage.to_f ]).to eq([ harlem, "percentage", 60.0 ])
    expect(run.instructor_name).to eq("Harlem Knight")
    expect(teaching(week_one)).to eq([ "Harlem Knight" ])

    get manage_course_setup_path(course)
    card = doc.at_css("[data-settings-card='course-instructors']").text.squish
    expect(card).to include("Instructors", "Harlem Knight", "60% of what a run takes in, after fees", "Add an instructor")
    expect(response.body).not_to include("turbo_confirm", "data-turbo-confirm")

    delete manage_course_instructor_path(course, person_id: harlem.id)
    expect(run.reload.course_offering_instructors).to be_empty
    expect(teaching(week_one)).to be_empty
  end

  it "leaves a run with its own instructors alone, and the run's tab says which it has" do
    CourseInstructors.add!(course, harlem)
    post manage_course_offering_update_instructor_path(run), params: { own_instructors: "1", instructor_person_ids: [ dee.id ] }
    expect(flash[:notice]).to eq("Saved. This run has its own instructors.")
    expect(run.reload).to be_own_instructors
    expect(run.instructor_people).to eq([ dee ])

    CourseInstructors.remove!(course, harlem.id)
    expect(run.reload.instructor_people).to eq([ dee ])

    get manage_edit_course_offering_path(run, tab: 1)
    card = doc.at_css("[data-run-card='instructors']")
    expect(card.text.squish).to include("Override the course's instructors for this run")
    expect(card.at_css("#run_own_instructors")["checked"]).to be_present

    CourseInstructors.add!(course, harlem)
    post manage_course_offering_update_instructor_path(run), params: { own_instructors: "0", instructor_person_ids: [ dee.id ] }
    expect(flash[:notice]).to eq("Saved. This run uses the course's instructors.")
    expect(run.reload.instructor_people).to eq([ harlem ])
    expect(teaching(week_three)).to eq([ "Harlem Knight" ])
  end

  it "gives one date its own guest instructor, who alone teaches it and is paid for it on the run's payout" do
    CourseInstructors.add!(course, harlem)
    create(:course_registration, course_offering: run, status: "confirmed", amount_cents: 20_000, cocoscout_fee_cents: 0)
    CoursePayoutCalculator.new(run).calculate!

    get manage_session_instructors_path(week_three)
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-date-level]").text.squish).to include("This is one date of Burlesque Workshop: Sunday, March 21, 2027.", "It uses this run's instructors: Harlem Knight.")

    post manage_session_instructors_path(week_three), params: { person_id: dee.id, kind: "guest", pay_dollars: "150" }
    expect(flash[:notice]).to eq("Dee Lovely teaches Sunday, March 21 as a guest instructor.")
    expect(teaching(week_three)).to eq([ "Dee Lovely" ])
    expect(teaching(week_one)).to eq([ "Harlem Knight" ])
    expect(CourseInstructors.session_words(week_three.reload)).to eq("with guest instructor Dee Lovely")
    expect(CourseInstructors.session_words(week_one)).to be_nil

    line = run.course_offering_payout.line_items.reload.detect { |item| item.calculation_details["type"] == "session_instructor" }
    expect([ line.payee, line.amount_cents, line.calculation_details["date_words"] ]).to eq([ dee, 15_000, "March 21" ])
    expect(CoursePayoutSettlement.new(run.course_offering_payout.reload).rows.map { |r| [ r[:name], r[:kind], r[:amount_cents] ] })
      .to include([ "Dee Lovely", "Guest instructor · March 21", 15_000 ])

    get manage_session_instructors_path(week_three)
    expect(doc.at_css("[data-date-instructor='#{dee.id}']").text.squish).to include("Dee Lovely", "Guest instructor, paid $150.00 for this date")
    get manage_edit_course_offering_path(run, tab: 2)
    expect(doc.at_css("[data-date-instructors='#{week_three.id}']").text.squish).to eq("Dee Lovely (guest instructor)")
    expect(doc.at_css("[data-date-instructors='#{week_one.id}']").text.squish).to eq("This run's instructors")

    patch manage_session_instructor_path(week_three, person_id: dee.id), params: { kind: "guest", pay_dollars: "175" }
    expect(line.reload.amount_cents).to eq(17_500)

    delete manage_session_instructors_path(week_three)
    expect(flash[:notice]).to eq("Sunday, March 21 uses this run's instructors again.")
    expect(teaching(week_three)).to eq([ "Harlem Knight" ])
    expect(run.course_offering_payout.line_items.reload.map { |item| item.calculation_details["type"] }).not_to include("session_instructor")
  end

  it "takes the first run's instructors as the course's, and a later run keeps its own only when it differs" do
    run.course_offering_instructors.create!(person: harlem, position: 0, payout_type: "flat", payout_cents: 50_000)
    CourseInstructors.adopt_run!(run)
    expect(CourseInstructors.of(course).map { |row| [ row.person, row.pay_words ] }).to eq([ [ harlem, "$500.00 per run" ] ])
    expect(run.reload).not_to be_own_instructors

    same = create(:course_offering, production: course, title: "Burlesque Workshop")
    same.course_offering_instructors.create!(person: harlem, position: 0)
    CourseInstructors.adopt_run!(same)
    expect(same.reload).not_to be_own_instructors
    expect(same.course_offering_instructors.sole.payout_cents).to eq(50_000)

    different = create(:course_offering, production: course, title: "Burlesque Workshop")
    different.course_offering_instructors.create!(person: dee, position: 0)
    CourseInstructors.adopt_run!(different)
    expect(different.reload).to be_own_instructors
    expect(different.instructor_people).to eq([ dee ])
  end

  it "refuses a date of another organization's course" do
    other = create(:production, organization: create(:organization), production_type: "course")
    theirs = create(:show, production: other, course_offering: create(:course_offering, production: other), event_type: "class")
    get manage_session_instructors_path(theirs)
    expect(response).to have_http_status(:not_found)
  end
end
