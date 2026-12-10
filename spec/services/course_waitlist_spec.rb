# frozen_string_literal: true

require "rails_helper"

# A full run's waitlist and a course's next run list (CourseWaitlist).
RSpec.describe CourseWaitlist do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, name: "Stars & Garters", course_waitlist: true) }
  let(:course) { create(:production, organization: org, name: "Improv 101", production_type: "course") }
  let(:run) { create(:course_offering, production: course, title: "Improv 101", price_cents: 10_000, capacity: 1) }
  let!(:first_class) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: Time.zone.local(2027, 3, 16, 19, 0)) }

  def student(email)
    user = create(:user, email_address: email)
    create(:person, user: user, email: email)
    user
  end

  def emails_to(address) = ActionMailer::Base.deliveries.select { |mail| mail.to == [ address ] }.map(&:subject)

  before do
    travel_to Time.zone.local(2027, 2, 1, 12, 0)
    ActionMailer::Base.deliveries.clear
  end

  it "is off until an organization enables it, and offered in line once it is" do
    fresh = create(:organization)
    expect(fresh).to have_attributes(course_waitlist: false, course_waitlist_offers: "in_line", course_waitlist_hold_hours: 24)
    theirs = create(:production, organization: fresh, production_type: "course")
    full = create(:course_offering, production: theirs, capacity: 1)
    create(:course_registration, course_offering: full)
    expect(described_class.open?(full.reload)).to be(false)
    fresh.update!(course_waitlist: true)
    expect(described_class.open?(full.reload)).to be(true)
    expect(described_class.settings(theirs.reload)).to be_in_line
  end

  it "takes names only while the run is full and the course takes a waitlist" do
    expect(described_class.open?(run)).to be(false)
    expect { described_class.join!(course, offering: run, name: "Dana", email: "dana@example.com") }.to raise_error(described_class::Error, "This run isn't taking a waitlist right now.")

    create(:course_registration, course_offering: run)
    expect(described_class.open?(run.reload)).to be(true)
    entry = perform_enqueued_jobs { described_class.join!(course, offering: run, name: " Dana  Scully ", email: "Dana@Example.com") }
    expect(entry.attributes.slice("name", "email", "status", "position", "organization_id")).to eq("name" => "Dana Scully", "email" => "dana@example.com", "status" => "waiting", "position" => 1, "organization_id" => org.id)
    expect(emails_to("dana@example.com")).to eq([ "You're on the waitlist for Improv 101" ])
    expect { described_class.join!(course, offering: run, name: "Dana", email: "dana@example.com") }.to raise_error(described_class::Error, /already on this run's waitlist/)

    org.update!(course_waitlist: false)
    expect(described_class.open?(run.reload)).to be(false)
    CourseSetup.ensure!(course).update!(waitlist: true, waitlist_offers: "by_hand", waitlist_hold_hours: 6)
    expect(described_class.settings(course.reload).to_h).to eq(on: true, offers: "by_hand", hold_hours: 6, own: true)
    expect(described_class.open?(run.reload)).to be(true)
  end

  it "offers a seat that comes back to the next person, holds it against everyone else, and passes it on when the time runs out" do
    registration = create(:course_registration, course_offering: run)
    dana = described_class.join!(course, offering: run, name: "Dana Scully", email: "dana@example.com")
    fox = described_class.join!(course, offering: run, name: "Fox Mulder", email: "fox@example.com")

    registration.update!(status: "cancelled")
    perform_enqueued_jobs { described_class.sweep!(run) }
    expect(dana.reload.attributes.slice("status", "offer_expires_at")).to eq("status" => "offered", "offer_expires_at" => 24.hours.from_now)
    expect(fox.reload).to be_waiting
    expect(emails_to("dana@example.com")).to include("A seat opened up in Improv 101")
    # The held seat counts as taken: the run stays full to everyone else.
    expect(run.reload.full?).to be(true)
    expect { CourseCheckout.start!(offering: run, user: student("walter@example.com")) }.to raise_error(CourseCheckout::Error, "This course is full")

    travel_to 25.hours.from_now
    perform_enqueued_jobs { CourseWaitlistJob.perform_now }
    expect(dana.reload.status).to eq("missed")
    expect(fox.reload.status).to eq("offered")
    expect(emails_to("dana@example.com")).to include("That seat in Improv 101 went to the next person")

    # Fox registers in the held seat, signed in with the email the offer went to.
    user = student("fox@example.com")
    held = CourseCheckout.start!(offering: run, user: user, entry: described_class.entry_for(run, user: user))
    expect(fox.reload.attributes.slice("status", "course_registration_id")).to eq("status" => "claimed", "course_registration_id" => held.id)
    expect(held.expires_at).to eq(fox.offer_expires_at)
    expect(run.reload.effective_registrations_count).to eq(1)
    held.update!(status: "confirmed", paid_at: Time.current)
    described_class.sweep!(run)
    expect(fox.reload.status).to eq("registered")
  end

  it "leaves a returned seat alone when the course offers by hand, until someone is chosen" do
    org.update!(course_waitlist_offers: "by_hand", course_waitlist_hold_hours: 48)
    registration = create(:course_registration, course_offering: run)
    dana = described_class.join!(course, offering: run, name: "Dana Scully", email: "dana@example.com")
    fox = described_class.join!(course, offering: run, name: "Fox Mulder", email: "fox@example.com")
    registration.update!(status: "refunded")
    described_class.sweep!(run)
    expect([ dana.reload.status, fox.reload.status ]).to eq(%w[waiting waiting])

    expect(described_class.offer!(fox)).to eq(fox)
    expect(fox.reload.offer_expires_at).to eq(48.hours.from_now)
    expect(described_class.offer!(dana)).to be_nil

    # Passing a held seat on frees it, and by hand nobody is offered it.
    described_class.leave!(fox)
    expect([ fox.reload.status, dana.reload.status, run.reload.full? ]).to eq([ "removed", "waiting", false ])
  end

  describe "the next run list" do
    let!(:dana) { described_class.join!(course, name: "Dana Scully", email: "dana@example.com") }
    let!(:fox) { described_class.join!(course, name: "Fox Mulder", email: "fox@example.com") }

    it "takes names for the course whatever its runs are doing, once per email" do
      expect([ dana.course_offering_id, dana.position, fox.position ]).to eq([ nil, 1, 2 ])
      expect { described_class.join!(course, name: "Dana", email: "dana@example.com") }.to raise_error(described_class::Error, /already on this course's next run list/)
      perform_enqueued_jobs
      expect(emails_to("fox@example.com")).to eq([ "We'll email you when Improv 101 runs again" ])
    end

    it "emails everyone that a run is open" do
      expect(perform_enqueued_jobs { described_class.open_to_list!(run, way: "everyone") }).to eq(2)
      expect([ dana.reload.status, dana.course_offering, run.reload.head_start? ]).to eq([ "invited", run, false ])
      expect(emails_to("dana@example.com")).to include("Improv 101 is open for registration")
      expect { described_class.open_to_list!(run, way: "everyone") }.to raise_error(described_class::Error, "Nobody is on the next run list.")
    end

    it "gives the list a head start: only its people can register until the days are up" do
      run.update!(capacity: 5)
      perform_enqueued_jobs { described_class.open_to_list!(run, way: "head_start", days: 3) }
      expect(run.reload.head_start_until).to eq(3.days.from_now)
      expect(run.accepting_registrations?).to be(false)
      expect(run.registration_closed_reason).to eq("Registration opens to everyone on Thursday, February 4")
      expect { CourseCheckout.start!(offering: run, user: student("walter@example.com")) }.to raise_error(CourseCheckout::Error, /opens to everyone on/)

      user = student("dana@example.com")
      held = CourseCheckout.start!(offering: run, user: user, entry: described_class.entry_for(run, user: user))
      expect(held).to be_pending
      expect(dana.reload.attributes.slice("status", "course_registration_id")).to eq("status" => "invited", "course_registration_id" => held.id)
      expect(ActionMailer::Base.deliveries.last.html_part&.body.to_s + ActionMailer::Base.deliveries.last.body.to_s).to include("registration opens to everyone on Thursday, February 4")

      travel_to 4.days.from_now
      expect(run.reload.accepting_registrations?).to be(true)
    end

    it "offers seats in line, each held for the hours chosen, and the rest wait on the run's waitlist" do
      described_class.open_to_list!(run, way: "in_line", hours: 12)
      expect(dana.reload.attributes.slice("status", "course_offering_id", "offer_expires_at")).to eq("status" => "offered", "course_offering_id" => run.id, "offer_expires_at" => 12.hours.from_now)
      expect(fox.reload.attributes.slice("status", "course_offering_id", "position")).to eq("status" => "waiting", "course_offering_id" => run.id, "position" => 2)
      expect { described_class.open_to_list!(run, way: "in_line", hours: 0) }.to raise_error(described_class::Error)
    end

    it "moves the people still waiting on a run that has started to the next run list" do
      create(:course_registration, course_offering: run)
      walter = described_class.join!(course, offering: run, name: "Walter Skinner", email: "walter@example.com")
      again = described_class.join!(course, offering: run, name: "Dana Scully", email: "dana@example.com")
      expect(described_class.move_to_next_run_list!(run)).to eq(1)
      expect(walter.reload.attributes.slice("course_offering_id", "status", "position")).to eq("course_offering_id" => nil, "status" => "waiting", "position" => 3)
      # Dana was already on the next run list: she is there once.
      expect(again.reload.status).to eq("removed")
    end
  end

  it "closes a run by itself once its closing time has passed" do
    run.update!(closes_at: Time.zone.local(2027, 2, 1, 11, 0))
    other = create(:course_offering, production: course, closes_at: Time.zone.local(2027, 2, 1, 13, 0))
    CourseWaitlistJob.perform_now
    expect([ run.reload.status, other.reload.status ]).to eq(%w[closed open])
  end
end
