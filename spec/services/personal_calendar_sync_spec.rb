# frozen_string_literal: true

require "rails_helper"

# Sync my calendar (Tim, 2026-12-10): one person's CocoScout dates on their
# own calendar. What goes on it (the same dates Home's calendar draws, less
# the kinds switched off), how an event reads, and when their Google
# calendar is written, written again, or has an event taken off. Google
# itself is a double here.
RSpec.describe PersonalCalendarSync do
  include ActiveJob::TestHelper

  let(:user) { create(:user) }
  let!(:person) { create(:person, user: user).tap { |p| user.update!(default_person: p) } }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", time_zone: "Central Time (US & Canada)") }
  let(:location) { create(:location, organization: org, name: "Stars & Garters", address1: "3914 N. Clark St.", address2: nil, city: "Chicago", state: "IL", postal_code: "60613") }
  let(:mainstage) { location.location_spaces.create!(name: "Mainstage") }
  let(:production) { create(:production, organization: org, name: "Rising Stars") }
  let(:role) { create(:role, production: production, name: "Magician") }
  let(:showtime) { 5.days.from_now.in_time_zone("Central Time (US & Canada)").change(hour: 19, min: 30) }
  let(:calendar) do
    PersonalCalendar.create!(user: user, google_status: "connected",
                             settings: { "calendar_id" => "cal-1", "calendar_name" => "My CocoScout calendar", "account_email" => "me@example.com" },
                             tokens: { "access_token" => "tok", "refresh_token" => "ref", "expires_at" => 50.minutes.from_now.iso8601 })
  end
  let(:api) { instance_double(GoogleCalendarApi) }
  let(:sync) { PersonalCalendarSync.new(calendar) }

  def show_at(time = showtime, **attrs)
    create(:show, { production: production, date_and_time: time, location: location, location_space: mainstage }.merge(attrs))
  end

  def cast_in(show, who = person)
    create(:show_person_role_assignment, show: show, role: role, assignable: who)
  end

  def entries = calendar.reload.entries(from: Time.current, to: 12.months.from_now)

  before do
    allow(GoogleCalendarApi).to receive(:new).with("tok").and_return(api)
    next_id = 0
    allow(api).to receive(:insert_event) { { "id" => "g#{next_id += 1}" } }
    allow(api).to receive(:update_event) { |_cal, id, _event| { "id" => id } }
    allow(api).to receive(:delete_event).and_return({})
    allow(api).to receive(:list_events).and_return({ "items" => [] })
    allow_any_instance_of(PersonalCalendarSync).to receive(:pause)
  end

  describe "what goes on the calendar" do
    it "is the dates they're in, and not the rest of the production's until they switch those on" do
      mine = show_at.tap { |show| cast_in(show) }
      other = show_at(showtime + 1.day)
      TalentPoolMembership.create!(talent_pool: production.effective_talent_pool, member: person)

      expect(entries.map(&:key)).to eq([ "show-#{mine.id}" ])

      calendar.update!(settings: calendar.settings.merge("kinds" => { "other" => true }))
      expect(entries.map(&:key)).to contain_exactly("show-#{mine.id}", "show-#{other.id}")
    end

    it "leaves out a kind that is switched off, and a canceled date" do
      cast_in(show_at)
      rehearsal = show_at(showtime + 1.day, event_type: "rehearsal").tap { |show| cast_in(show) }
      canceled = show_at(showtime + 2.days, canceled: true).tap { |show| cast_in(show) }

      expect(entries.map(&:key)).not_to include("show-#{canceled.id}")
      expect(entries.map(&:key)).to include("show-#{rehearsal.id}")

      calendar.update!(settings: calendar.settings.merge("kinds" => { "rehearsal" => false }))
      expect(entries.map(&:key)).not_to include("show-#{rehearsal.id}")
    end

    it "carries every session of a course they're taking" do
      course = create(:production, organization: org, production_type: "course", name: "Improv 101")
      offering = create(:course_offering, production: course, title: "Improv 101")
      session = create(:show, production: course, course_offering_id: offering.id, event_type: "class", date_and_time: showtime)
      create(:course_registration, course_offering: offering, person: person)

      entry = entries.find { |e| e.key == "course-#{session.id}" }
      expect(entry.title).to eq("Improv 101")

      calendar.update!(settings: calendar.settings.merge("kinds" => { "course_student" => false }))
      expect(entries).to be_empty
    end
  end

  describe PersonalCalendarEntry do
    it "titles a show with their role and their call time, and starts the block at the call" do
      show = show_at(call_time: showtime - 1.hour, call_time_enabled: true).tap { |s| cast_in(s) }
      entry = entries.first

      expect(entry.title).to eq("Rising Stars · Magician · call 6:30, show 7:30")
      expect(entry.starts_at).to eq(showtime - 1.hour)
      expect(entry.place).to eq("Mainstage, #{location.full_address}")
      expect(entry.payload[:start][:timeZone]).to eq("America/Chicago")
      expect(entry.payload[:description]).to include("Open it in CocoScout", "/my/shows/#{show.id}", "Call time 6:30 pm · Show time 7:30 pm")
      # Google takes only a to v and digits in an event's id.
      expect(entry.event_id).to eq("cocomines#{show.id}").and match(/\A[a-v0-9]+\z/)
    end

    it "reads the way each switch says" do
      show_at(call_time: showtime - 1.hour, call_time_enabled: true).tap { |s| cast_in(s) }
      calendar.update!(settings: calendar.settings.merge("title" => { "role" => false, "call_time" => false, "start_at_call" => false }))
      entry = entries.first

      expect(entry.title).to eq("Rising Stars")
      expect(entry.starts_at).to eq(showtime)
    end

    it "names the kind of event in front of a rehearsal" do
      show_at(event_type: "rehearsal").tap { |s| cast_in(s) }

      expect(entries.first.title).to eq("Rehearsal · Rising Stars · Magician")
    end
  end

  describe "keeping the Google calendar" do
    it "writes each date once, and makes no call for a date that hasn't changed" do
      show = show_at.tap { |s| cast_in(s) }

      sync.sync_all!
      expect(api).to have_received(:insert_event).with("cal-1", hash_including(id: "cocomines#{show.id}", summary: "Rising Stars · Magician")).once
      expect(calendar.reload.events.pluck(:key)).to eq([ "show-#{show.id}" ])
      expect(calendar.last_synced_at).to be_present

      PersonalCalendarSync.new(calendar.reload).sync_all!
      expect(api).to have_received(:insert_event).once
      expect(api).not_to have_received(:update_event)
    end

    it "writes a moved date again, and takes off a date they're no longer in" do
      show = show_at
      assignment = cast_in(show)
      sync.sync_all!

      show.update!(date_and_time: showtime + 1.hour)
      PersonalCalendarSync.new(calendar.reload).sync_all!
      expect(api).to have_received(:update_event).with("cal-1", "g1", hash_including(summary: "Rising Stars · Magician")).once

      assignment.destroy!
      PersonalCalendarSync.new(calendar.reload).sync_all!
      expect(api).to have_received(:delete_event).with("cal-1", "g1")
      expect(calendar.reload.events).to be_empty
    end

    it "says so on the calendar when Google no longer lets CocoScout in" do
      cast_in(show_at)
      allow(api).to receive(:insert_event).and_raise(GoogleCalendarApi::Unauthorized, "invalid_grant")

      sync.sync_all!
      expect(calendar.reload.google_status).to eq("error")
      expect(calendar.last_error).to include("Connect Google Calendar again")
    end
  end

  describe "noticing a change" do
    it "asks for their calendar a moment after a role is given, once however many roles are given" do
      calendar
      show = show_at
      clear_enqueued_jobs

      perform_enqueued_jobs(only: PersonalCalendarFanOutJob) do
        cast_in(show)
        create(:show_person_role_assignment, show: show, role: create(:role, production: production, name: "MC"), assignable: person)
      end

      expect(enqueued_jobs.count { |job| job["job_class"] == "PersonalCalendarSyncJob" }).to eq(1)
      expect(calendar.reload.sync_requested_at).to be_present
    end

    it "asks for the calendars of the people in a production when one of its dates moves" do
      calendar
      show = show_at.tap { |s| cast_in(s) }
      calendar.update_column(:sync_requested_at, nil)
      clear_enqueued_jobs

      perform_enqueued_jobs(only: PersonalCalendarFanOutJob) { show.update!(date_and_time: showtime + 1.hour) }

      expect(enqueued_jobs.count { |job| job["job_class"] == "PersonalCalendarSyncJob" }).to eq(1)
    end

    it "does no work at all while nobody has connected a Google calendar" do
      show = show_at
      clear_enqueued_jobs

      cast_in(show)
      show.update!(date_and_time: showtime + 1.hour)

      expect(enqueued_jobs.map { |job| job["job_class"] }).not_to include("PersonalCalendarFanOutJob", "PersonalCalendarSyncJob")
    end
  end
end
