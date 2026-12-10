# frozen_string_literal: true

require "rails_helper"

# One session's settings (Manage::CourseSessionsController): the "Manage
# session" modal on a run's Sessions list, whose Details tab holds when the
# session is held, where, and what students see it called.
RSpec.describe "Manage session (a course run's session)", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, name: "Stars & Garters", owner: owner) }
  let(:course) { create(:production, organization: org, name: "Burlesque Workshop", production_type: "course") }
  let(:run) { create(:course_offering, production: course, title: "Burlesque Workshop", price_cents: 20_000, capacity: 20) }
  let(:venue) { create(:location, organization: org, name: "Stars and Garters") }
  let!(:studio_b) { venue.location_spaces.create!(name: "Studio B") }
  let(:annex) { create(:location, organization: org, name: "The Annex") }
  let!(:week_one) do
    create(:show, production: course, course_offering: run, event_type: "class", location: venue, duration_minutes: 120,
                  date_and_time: Time.zone.local(2027, 3, 7, 18, 0))
  end
  let!(:week_three) do
    create(:show, production: course, course_offering: run, event_type: "class", location: venue, duration_minutes: 120,
                  date_and_time: Time.zone.local(2027, 3, 21, 18, 0))
  end

  before do
    travel_to Time.zone.local(2027, 2, 1, 12, 0)
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    annex
  end

  def doc = Nokogiri::HTML(response.body)

  it "draws one Manage session button per session, and a modal with the session's details" do
    get manage_edit_course_offering_path(run, tab: 2)
    expect(doc.at_css("button[data-modal-id='session-settings-#{week_three.id}']").text.squish).to eq("Manage session")

    modal = doc.at_css("#session-settings-#{week_three.id}")
    expect(modal["class"].split).to include("hidden")
    expect(modal.at_css("h3").text.squish).to eq("Manage session: Sunday, March 21 at 6:00 PM")
    expect(modal.at_css("h3 + p").text.squish).to eq("Burlesque Workshop · run starting March 7, 2027 · Session 2 of 2")
    expect(modal.at_css("[data-session-level]").text.squish).to eq("Settings for this session only. Everything else comes from this run's settings.")
    expect(modal.css("[data-tabs-target='tab']").map { |tab| tab.text.squish }).to eq(%w[Details Instructors])
    expect(modal.css("[data-tabs-target='panel']").map { |panel| panel["class"].to_s.split.include?("hidden") }).to eq([ false, true ])

    form = modal.at_css("form[data-session-details]")
    expect([ form["action"], form.at_css("input[name='_method']")["value"] ]).to eq([ manage_course_session_path(week_three), "patch" ])
    expect(form.at_css("input[name='day']")["value"]).to eq("2027-03-21")
    expect(form.at_css("input[name='starts']")["value"]).to eq("18:00")
    expect(form.at_css("input[name='duration_minutes']")["value"]).to eq("120")
    expect(form.css("select[name='location_id'] option[selected]").map(&:text)).to eq([ "Stars and Garters" ])
    expect(form.css("select[name='location_id'] option").map(&:text)).to include("The Annex")
    expect(form.css("select[name='location_space_id'] option").map(&:text)).to include("Entire venue", "Studio B")
    expect(form.text.squish).to include("When", "Where", "What students see it called", "Cancel this session", "Close", "Save")
    expect(form.at_css("[data-session-cancel]")["href"]).to eq(manage_new_date_change_path(course, week_three))
    # No one is registered, so nothing is said about an email to students.
    expect(form.at_css("[data-session-students]")).to be_nil
    expect(response.body).not_to include("turbo_confirm", "data-turbo-confirm")
  end

  it "saves a session's day, start, length, place, and name" do
    patch manage_course_session_path(week_three),
          params: { day: "2027-03-23", starts: "19:30", duration_minutes: "90", location_id: venue.id, location_space_id: studio_b.id, name: "Tech rehearsal" }
    expect(response).to redirect_to(manage_edit_course_offering_path(run, tab: 2))
    expect(flash[:notice]).to eq("Saved.")
    week_three.reload
    expect([ week_three.date_and_time, week_three.duration_minutes, week_three.location, week_three.location_space, week_three.name_subtitle ])
      .to eq([ Time.zone.local(2027, 3, 23, 19, 30), 90, venue, studio_b, "Tech rehearsal" ])

    # Online, with how to join; and back to a location, whose room must be its own.
    patch manage_course_session_path(week_three), params: { day: "2027-03-23", starts: "19:30", is_online: "true", online_location_info: "The link is emailed the day before" }
    expect([ week_three.reload.is_online, week_three.online_location_info ]).to eq([ true, "The link is emailed the day before" ])
    patch manage_course_session_path(week_three), params: { day: "2027-03-23", starts: "19:30", is_online: "false", location_id: annex.id, location_space_id: studio_b.id, name: "" }
    week_three.reload
    expect([ week_three.is_online, week_three.location, week_three.name_subtitle ]).to eq([ false, annex, nil ])
    expect(week_three.location_space&.location).to eq(annex).or be_nil
  end

  it "sends nothing when a session moves after students registered, and offers the email to review" do
    registration = create(:course_registration, course_offering: run, status: "confirmed", amount_cents: 20_000, cocoscout_fee_cents: 0)
    registration.update_columns(told_sessions: CourseSessionChange.snapshot(run))

    get manage_edit_course_offering_path(run, tab: 2)
    expect(doc.at_css("#session-details-#{week_three.id} [data-session-students]").text.squish)
      .to eq("1 student is registered. If you change the day, the start, or the place, you review the email about it before anything is sent to them.")
    expect(doc.at_css("[data-session-change-waiting]")).to be_nil

    expect do
      patch manage_course_session_path(week_three), params: { day: "2027-03-23", starts: "18:00", duration_minutes: "120", location_id: venue.id }
    end.not_to have_enqueued_mail
    expect(flash[:notice]).to eq("Saved. 1 student registered before a session changed. Review the email to them below; nothing is sent until you send it.")
    follow_redirect!
    box = doc.at_css("[data-session-change-waiting]")
    expect(box.text.squish).to include("A session moved", "Students registered before a session changed", "Review the email")
    expect(box.at_css("a")["href"]).to eq(manage_course_offering_change_path(run))
  end

  it "keeps what was entered and says what is wrong when the save cannot be made" do
    patch manage_course_session_path(week_three), params: { day: "", starts: "19:30", location_id: venue.id, name: "Tech rehearsal" }, as: :turbo_stream
    expect(response).to have_http_status(:unprocessable_content)
    stream = Nokogiri::HTML.fragment(response.body).at_css("turbo-stream")
    expect([ stream["action"], stream["target"] ]).to eq([ "update", "session-details-#{week_three.id}" ])
    form = Nokogiri::HTML.fragment(stream.at_css("template").inner_html)
    expect(form.at_css("[data-session-details-alert]").text.squish).to eq("Enter the day this session is held and the time it starts.")
    expect(form.at_css("input[name='starts']")["value"]).to eq("19:30")
    expect(form.at_css("input[name='name']")["value"]).to eq("Tech rehearsal")
    expect(week_three.reload.date_and_time).to eq(Time.zone.local(2027, 3, 21, 18, 0))

    patch manage_course_session_path(week_three), params: { day: "2027-03-23", starts: "19:30", location_id: create(:location).id }
    expect(response).to redirect_to(manage_edit_course_offering_path(run, tab: 2, session: week_three.id))
    expect(flash[:alert]).to eq("Choose the location this session is held at.")
    follow_redirect!
    expect(doc.at_css("#session-settings-#{week_three.id}")["class"].split).not_to include("hidden")
  end

  it "offers to bring a canceled session back, and marks it on the list" do
    week_three.update!(canceled: true)
    get manage_edit_course_offering_path(run, tab: 2)
    expect(doc.css("[data-session-canceled-badge]").size).to eq(1)
    details = doc.at_css("#session-details-#{week_three.id}")
    expect(details.at_css("[data-session-canceled]").text.squish).to include("This session is canceled.")
    expect(details.at_css("[data-session-restore]")["href"]).to eq(manage_new_date_restore_path(course, week_three))
    expect(details.at_css("[data-session-cancel]")).to be_nil
  end

  it "reads a session set by another organization's contract only, name and all" do
    host = create(:organization, name: "Babs Comedy Club")
    booked = create(:show, production: create(:production, organization: host), date_and_time: week_one.date_and_time)
    week_one.update_columns(linked_show_id: booked.id)
    get manage_edit_course_offering_path(run, tab: 2)
    details = doc.at_css("#session-details-#{week_one.id}")
    expect(details.at_css("[data-session-set-by='followed']").text.squish)
      .to include("This session's day, time, and place are set by Babs Comedy Club's contract.", "Request a change from Babs Comedy Club in Contracts.")
    expect(details.css("input[name='day'], input[name='name'], button[type='submit']")).to be_empty

    patch manage_course_session_path(week_one), params: { day: "2027-03-09", starts: "19:00", name: "Tech rehearsal" }
    expect([ week_one.reload.date_and_time, week_one.secondary_name_before_type_cast ]).to eq([ Time.zone.local(2027, 3, 7, 18, 0), week_one.secondary_name ])
    expect(week_one.name_subtitle).to be_nil
  end

  it "is the organization's own sessions only, for someone who can manage courses" do
    other = create(:production, organization: create(:organization), production_type: "course")
    theirs = create(:show, production: other, course_offering: create(:course_offering, production: other), event_type: "class")
    patch manage_course_session_path(theirs), params: { day: "2027-03-23", starts: "19:30" }
    expect(response).to have_http_status(:not_found)
  end
end
