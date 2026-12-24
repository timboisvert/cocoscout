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

    get manage_course_setup_path(course, section: "instructors")
    expect(doc.at_css("[data-settings-sections]").text.squish).to include("Regular price", "Prices by period", "Seats", "Instructors", "Approval")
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
    org.update!(course_instructor_pay: "cocoscout")
    # Paid out when the run is over, so a date still to come is on the payout
    # (after each session, a date's own pay joins once that date has ended).
    run.update!(payout_timing: "run_end")
    # A second run that has not finished, so this one has a course above it to differ from.
    create(:course_offering, production: course, title: "Burlesque Workshop", price_cents: 20_000, capacity: 20)
    CourseInstructors.add!(course, harlem)
    create(:course_registration, course_offering: run, status: "confirmed", amount_cents: 20_000, cocoscout_fee_cents: 0)
    CoursePayoutCalculator.new(run).calculate!

    # A session's instructors are a tab of its "Manage session" modal on the
    # run's Sessions list: the old page's address opens the list with that
    # session's modal on that tab.
    get manage_session_instructors_path(week_three)
    expect(response).to redirect_to(manage_edit_course_offering_path(run, tab: 2, session: week_three.id, part: "instructors"))
    follow_redirect!
    modal = doc.at_css("#session-settings-#{week_three.id}")
    expect(modal["class"].split).not_to include("hidden")
    expect(doc.at_css("#session-settings-#{week_one.id}")["class"].split).to include("hidden")
    expect(modal.at_css("h3").text.squish).to eq("Manage session: Sunday, March 21 at 6:00 PM")
    expect(modal.at_css("[data-tabs-initial-tab-value]")["data-tabs-initial-tab-value"]).to eq("1")
    expect(modal.css("[data-tabs-target='panel']").map { |panel| panel["class"].to_s.split.include?("hidden") }).to eq([ true, false ])
    expect(modal.text.squish).to include("Override the run's instructors for this session", "Off: this session is taught by the run's instructors, Harlem Knight.",
                                         "Who teaches this session", "Listed as", "Pay for this session", "Done")
    expect(modal.at_css("[data-date-level]")["data-date-level"]).to eq("run")
    # Off, where someone is added stays put away until the switch is turned on.
    expect(modal.at_css("[data-date-instructor-add]")["class"].split).to include("hidden")
    expect(doc.at_css("button[data-modal-id='session-settings-#{week_three.id}']").text.squish).to eq("Manage session")

    # A change made in the modal comes back as a stream that redraws the
    # modal's body and the date's line in the list, so the modal stays open.
    post manage_session_instructors_path(week_three), params: { person_id: dee.id, kind: "guest", pay_dollars: "150" }, as: :turbo_stream
    expect(response.media_type).to eq("text/vnd.turbo-stream.html")
    streams = Nokogiri::HTML.fragment(response.body).css("turbo-stream").to_h { |stream| [ stream["target"], stream.at_css("template").inner_html ] }
    expect(streams.keys).to eq([ "date-instructors-body-#{week_three.id}", "date-instructors-picker-#{week_three.id}", "date-instructors-summary-#{week_three.id}" ])
    body = Nokogiri::HTML.fragment(streams["date-instructors-body-#{week_three.id}"])
    expect(body.at_css("[data-date-instructors-notice]").text.squish).to eq("Dee Lovely teaches Sunday, March 21 as a guest instructor.")
    expect(body.at_css("[data-date-level]").text.squish).to include("On: only the people listed here teach this session, in place of the run's (Harlem Knight).")
    # Turning the switch off sends the session back to the run's instructors.
    off = body.at_css("[data-date-level] form")
    expect([ off["action"], off.at_css("input[name='_method']")["value"], off.at_css("input[type='checkbox']")["checked"] ])
      .to eq([ manage_session_instructors_path(week_three), "delete", "checked" ])
    expect(body.at_css("[data-date-instructor-add]")["class"].split).not_to include("hidden")
    expect(Nokogiri::HTML.fragment(streams["date-instructors-summary-#{week_three.id}"]).text.squish).to eq("Dee Lovely (guest instructor)")
    expect(teaching(week_three)).to eq([ "Dee Lovely" ])
    expect(teaching(week_one)).to eq([ "Harlem Knight" ])
    expect(CourseInstructors.session_words(week_three.reload)).to eq("with guest instructor Dee Lovely")
    expect(CourseInstructors.session_words(week_one)).to be_nil

    line = run.course_offering_payout.line_items.reload.detect { |item| item.calculation_details["type"] == "session_instructor" }
    expect([ line.payee, line.amount_cents, line.calculation_details["date_words"] ]).to eq([ dee, 15_000, "March 21" ])
    expect(CoursePayoutSettlement.new(run.course_offering_payout.reload).rows.map { |r| [ r[:name], r[:kind], r[:amount_cents] ] })
      .to include([ "Dee Lovely", "Guest instructor · March 21", 15_000 ])

    get manage_edit_course_offering_path(run, tab: 2)
    expect(doc.at_css("[data-date-instructor='#{dee.id}']").text.squish).to include("Dee Lovely", "Guest instructor, paid $150.00 for this session")
    expect(doc.at_css("[data-session-dates]")["data-session-dates"]).to eq("own")
    expect(doc.at_css("[data-add-sessions]")).to be_present
    # One button per session; the old "Manage Sessions" button to the whole
    # course's list and the row's separate buttons are gone.
    expect(doc.css("[data-session-dates] ~ div button[data-modal-id]").map { |b| b.text.squish }.uniq).to eq([ "Manage session" ])
    expect(response.body).not_to include("Manage Sessions", "Time and place")
    expect(doc.at_css("[data-run-level]").text.squish).to include("Settings for the run starting March 7, 2027 only.", "uses Burlesque Workshop's settings", "Change them for every run")
    expect(doc.at_css("[data-date-instructors='#{week_three.id}']").text.squish).to eq("Dee Lovely (guest instructor)")
    expect(doc.at_css("[data-date-instructors='#{week_one.id}']").text.squish).to eq("This run's instructors")

    patch manage_session_instructor_path(week_three, person_id: dee.id), params: { kind: "guest", pay_dollars: "175" }
    expect(line.reload.amount_cents).to eq(17_500)

    delete manage_session_instructors_path(week_three)
    expect(flash[:notice]).to eq("Sunday, March 21 uses this run's instructors again.")
    expect(teaching(week_three)).to eq([ "Harlem Knight" ])
    expect(run.course_offering_payout.line_items.reload.map { |item| item.calculation_details["type"] }).not_to include("session_instructor")
  end

  # Who sets a run's dates (CourseSessionDates): the organization itself,
  # one of its contracts, or another organization's contract.
  describe "a run whose dates a contract sets" do
    it "sends dates to the contract when the run is under one of the organization's contracts, with the link locked off Pro" do
      contract = create(:contract, :active, organization: org, contractor_name: "Harlem Knight Studio")
      run.update!(contract: contract)
      get manage_edit_course_offering_path(run, tab: 2)
      box = doc.at_css("[data-session-dates='contract']")
      expect(box.text.squish).to include("These dates are set by your contract with Harlem Knight Studio.", "a date is added, moved, or removed on the contract",
                                         "Who teaches each session is still chosen here, with Manage session.", "Open the contract")
      expect(box.at_css("a")["href"]).to eq(manage_contract_path(contract))
      expect(box.at_css("[data-action='click->upgrade-modal#open']")).to be_present
      expect(doc.at_css("[data-add-sessions]")).to be_nil
      expect(doc.at_css("button[data-modal-id='session-settings-#{week_one.id}']")).to be_present
      # The session's day, time, and place are read-only under a contract,
      # with the contract one button away; its name can still be changed.
      details = doc.at_css("#session-details-#{week_one.id}")
      expect(details.at_css("[data-session-set-by='contract']").text.squish).to include("This session's day, time, and place are set by your contract with Harlem Knight Studio.", "Open the contract")
      expect(details.css("input[name='day'], input[name='starts'], select[name='location_id']")).to be_empty
      expect(details.at_css("[data-session-shown='day']").text.squish).to eq("Sunday, March 7, 2027")
      expect(details.at_css("input[name='name']")).to be_present
      expect(details.at_css("[data-session-cancel]")).to be_nil
      patch manage_course_session_path(week_one), params: { name: "Tech rehearsal", day: "2027-03-09", starts: "19:00" }
      expect([ week_one.reload.secondary_name, week_one.date_and_time ]).to eq([ "Tech rehearsal", Time.zone.local(2027, 3, 7, 18, 0) ])

      rules = [ { type: "single", datetime: "2027-03-28T18:00", duration_minutes: 120 } ].to_json
      expect { post manage_course_offering_add_sessions_path(run), params: { session_rules_json: rules } }.not_to change { run.sessions.count }
      expect(flash[:alert]).to eq("This run's dates are set by your contract with Harlem Knight Studio. Add dates on the contract.")

      org.update!(comped_indefinitely: true)
      get manage_edit_course_offering_path(run, tab: 2)
      expect(doc.at_css("[data-session-dates='contract'] [data-action='click->upgrade-modal#open']")).to be_nil
    end

    it "says another organization's contract sets the dates when they follow its bookings" do
      venue = create(:organization, name: "Babs Comedy Club")
      booked = create(:show, production: create(:production, organization: venue), date_and_time: week_one.date_and_time)
      week_one.update_columns(linked_show_id: booked.id)
      get manage_edit_course_offering_path(run, tab: 2)
      box = doc.at_css("[data-session-dates='followed']")
      expect(box.text.squish).to include("These dates are set by Babs Comedy Club's contract.", "They move or cancel when Babs Comedy Club changes them on the contract",
                                         "Request a change from Babs Comedy Club in Contracts.", "Open Contracts")
      expect(doc.at_css("[data-add-sessions]")).to be_nil

      rules = [ { type: "single", datetime: "2027-03-28T18:00", duration_minutes: 120 } ].to_json
      expect { post manage_course_offering_add_sessions_path(run), params: { session_rules_json: rules } }.not_to change { run.sessions.count }
      expect(flash[:alert]).to eq("This run's dates are set by Babs Comedy Club's contract. Request a change from Babs Comedy Club in Contracts.")
    end

    it "adds sessions on the run's settings when the organization schedules the run itself" do
      rules = [ { type: "single", datetime: "2027-03-28T18:00", duration_minutes: 120 } ].to_json
      expect { post manage_course_offering_add_sessions_path(run), params: { session_rules_json: rules } }.to change { run.sessions.count }.by(1)
    end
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

  # Tim, 2026-12-10: no override lines where there is one run, or one date.
  it "saves the only run's instructors for the course, with no switch" do
    CourseInstructors.add!(course, harlem)
    get manage_edit_course_offering_path(run, tab: 1)
    expect(doc.at_css("[data-run-card='instructors']")).to be_nil
    expect(doc.at_css("#run_own_instructors")).to be_nil
    expect(doc.at_css("input[name='for_course'][form='instructor-form']")["value"]).to eq("1")
    expect(response.body).not_to include("Override the course's instructors")

    post manage_course_offering_update_instructor_path(run), params: { for_course: "1", instructor_person_ids: [ harlem.id, dee.id ] }
    expect(flash[:notice]).to eq("Saved.")
    expect(run.reload.own_instructors?).to be(false)
    expect(CourseInstructors.of(course).map { |row| row.person.name }).to eq([ "Harlem Knight", "Dee Lovely" ])
    expect(run.course_offering_instructors.order(:position).map { |row| row.person.name }).to eq([ "Harlem Knight", "Dee Lovely" ])
    expect(teaching(week_one)).to eq([ "Dee Lovely", "Harlem Knight" ])

    # A run with its own instructors keeps its switch, and a second run brings it back.
    create(:course_offering, production: course, title: "Burlesque Workshop", price_cents: 20_000, capacity: 20)
    get manage_edit_course_offering_path(run, tab: 1)
    expect(doc.at_css("[data-run-card='instructors']").text.squish).to include("Override the course's instructors for this run")
    post manage_course_offering_update_instructor_path(run), params: { for_course: "1", instructor_person_ids: [ dee.id ] }
    expect(CourseInstructors.of(course).map { |row| row.person.name }).to eq([ "Harlem Knight", "Dee Lovely" ])
    expect(run.reload.own_instructors?).to be(true)
  end

  it "shows a run's only date its run's instructors, with no switch" do
    CourseInstructors.add!(course, harlem)
    week_three.update!(canceled: true)
    get manage_edit_course_offering_path(run, tab: 2, session: week_one.id, part: "instructors")
    body = doc.at_css("[data-date-instructors-body='#{week_one.id}']")
    expect(body.at_css("[data-date-level]")["data-date-level"]).to eq("only")
    expect(body.text.squish).to include("Who teaches this session", "Harlem Knight.", "Change instructors")
    expect(body.text).not_to include("Override the run's instructors")
    expect(doc.at_css("#session-settings-#{week_one.id} [data-session-level]")).to be_nil
    expect(doc.at_css("[data-date-instructors='#{week_one.id}']").text.squish).to eq("Harlem Knight")

    # A second date brings the switch back.
    week_three.update!(canceled: false)
    get manage_edit_course_offering_path(run, tab: 2, session: week_one.id, part: "instructors")
    expect(doc.at_css("[data-date-instructors-body='#{week_one.id}']").text.squish).to include("Override the run's instructors for this session")
    expect(doc.at_css("[data-date-instructors='#{week_one.id}']").text.squish).to eq("This run's instructors")
  end

  it "refuses a date of another organization's course" do
    other = create(:production, organization: create(:organization), production_type: "course")
    theirs = create(:show, production: other, course_offering: create(:course_offering, production: other), event_type: "class")
    get manage_session_instructors_path(theirs)
    expect(response).to have_http_status(:not_found)
  end
end
