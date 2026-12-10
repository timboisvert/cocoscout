# frozen_string_literal: true

require "rails_helper"

# The dates someone teaches, on My calendar and the calendar synced from it:
# a session with its own instructors (a guest, or someone covering) is theirs,
# and no longer its run's instructor's (CourseInstructors.for_session).
RSpec.describe MyCalendar, "the sessions someone teaches" do
  let(:org) { create(:organization) }
  let(:course) { create(:production, organization: org, name: "Improv 101", production_type: "course") }
  let(:run) { create(:course_offering, production: course, title: "Improv 101", status: "open") }
  let(:lead_user) { create(:user) }
  let(:guest_user) { create(:user) }
  let(:lead) { create(:person, user: lead_user, email: lead_user.email_address, name: "Lead Instructor") }
  let(:guest) { create(:person, user: guest_user, email: guest_user.email_address, name: "Guest Star") }
  let!(:first) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: 7.days.from_now.change(hour: 18)) }
  let!(:second) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: 14.days.from_now.change(hour: 18)) }

  def teaching(user)
    described_class.new(user, types: %w[course]).events.select { |event| event[:kind] == "course_instructor" }
                   .map { |event| [ event[:record].id, event[:subtitle] ] }
  end

  before do
    CourseOfferingInstructor.create!(course_offering: run, person: lead, position: 0)
  end

  it "lists every session for the run's instructor until a session has its own" do
    expect(teaching(lead_user)).to contain_exactly([ first.id, "Instructor" ], [ second.id, "Instructor" ])
    expect(teaching(guest_user)).to be_empty

    CourseInstructors.add_to_session!(second, guest, kind: "guest", pay_cents: nil)
    expect(teaching(lead_user)).to eq([ [ first.id, "Instructor" ] ])
    expect(teaching(guest_user)).to eq([ [ second.id, "Guest instructor" ] ])
  end
end
