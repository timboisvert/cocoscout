# frozen_string_literal: true

require "rails_helper"

# A course's sign-up page offers the mailing list boxes a ticket checkout
# does (Newsletters, step 1, item 7; Tim, 2026-12-06: "Yes, draw it", then
# "build it now"): the organization's own box on every course, and for a run
# tied to a live contract the contractor's, who is the course's producer
# ("it's not the teacher. It's the course producer it should show").
RSpec.describe "Mailing list boxes on a course's sign-up page", type: :request do
  # Before anything is made: the run opening is what notifies.
  before do
    travel_to Time.zone.local(2026, 12, 9, 12, 0)
    FollowerTemplates.ensure!
  end

  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars & Garters") }
  # The course's producer, under contract.
  let!(:producer_user) { create(:user) }
  let!(:producer) { create(:person, user: producer_user, name: "Dan Example").tap { |one| producer_user.update!(default_person: one) } }
  let!(:contractor) { create(:contractor, organization: venue, person: producer, name: "Dan Example") }
  let!(:production) { create(:production, organization: venue, production_type: "course", name: "Card Magic for Beginners") }
  let!(:contract) do
    create(:contract, :draft, organization: venue, production: production, contractor: contractor,
                              contractor_name: contractor.name, contractor_email: contractor.email).tap do |one|
      answer_tickets(one, "none")
      one.update!(status: :active, activated_at: Time.current)
    end
  end
  let(:first_session) { Time.zone.local(2027, 1, 17, 13, 0) }
  let!(:offering) { create(:course_offering, production: production, contract: contract, title: "Card Magic for Beginners", price_cents: 0, capacity: 12) }
  let!(:session_show) { create(:show, production: production, course_offering: offering, event_type: "class", date_and_time: first_session, duration_minutes: 120) }
  # The student.
  let(:password) { "Password123!" }
  let(:student_user) { create(:user, password: password) }
  let!(:student) { create(:person, user: student_user, email: student_user.email_address, name: "Jordan Avery") }

  def sign_in_student
    post handle_signin_path, params: { email_address: student_user.email_address, password: password }
  end

  def start(run = offering)
    post my_course_checkout_path(code: run.short_code)
    run.course_registrations.order(:id).last
  end

  def register!(run = offering, ticked: nil)
    registration = start(run)
    travel 5.seconds
    params = ticked.nil? ? {} : { follow_list_ids: [ "" ] + ticked.map(&:id) }
    post my_course_checkout_pay_path(code: run.short_code, token: registration.token), params: params
    registration.reload
  end

  def list = venue.mailing_lists.find_by(contractor: contractor)
  def main = MailingList.main_for!(venue)
  def theirs = ContractConnection.connected.find_by!(contract: contract).linked_organization
  def doc = Nokogiri::HTML(response.body)

  describe "the list" do
    it "is made when a run under the contract opens, and the contractor's side is notified in a course's words" do
      expect(list).to have_attributes(name: "Dan Example", shared_with_contractor: true, contractor_offers: true)
      expect(MailingList.for_course(offering).map(&:box_words)).to eq([ "Send me news from Stars & Garters", "Send me news from Dan Example" ])
      notice = producer_user.notifications.where(category: "followers", kind: "mailing_list_offered_course").sole
      expect(notice.title).to eq("Stars & Garters now offers your mailing list when people register for Card Magic for Beginners.")
      expect(producer_user.notifications.where(kind: "mailing_list_offered")).to be_empty
    end

    it "is left alone while no run is open, and says why" do
      offering.update!(status: :completed)
      other = create(:contractor, organization: venue, name: "Somebody Else")
      quiet = create(:contract, :draft, organization: venue, contractor: other, contractor_name: other.name, contractor_email: other.email,
                                        production: create(:production, organization: venue, production_type: "course", name: "Clowning"))
      answer_tickets(quiet, "none")
      quiet.update!(status: :active, activated_at: Time.current)
      create(:course_offering, production: quiet.production, contract: quiet, status: :draft)

      expect(venue.mailing_lists.find_by(contractor: other)).to be_nil
      expect(ContractMailingLists.left_alone_because(quiet)).to eq("No run of the course is open for registration, so there is no sign-up page.")
    end
  end

  describe "the checkout" do
    before { sign_in_student }

    it "shows the organization's box and the contractor's, ticked to start, in the card that says who is registering" do
      registration = start
      get my_course_checkout_show_path(code: offering.short_code, token: registration.token)
      boxes = doc.css("[data-follow-boxes] label")
      expect(boxes.map { |box| box.text.squish }).to eq([ "Send me news from Stars & Garters",
                                                          "Send me news from Dan ExampleDan Example and Stars & Garters can both email you." ])
      expect(boxes.map { |box| box.at_css("input")["checked"] }).to all(be_present)
      expect(boxes.map { |box| box.at_css("input")["class"] }).to all(include("accent-pink-500"))
      expect(doc.at_css("[data-follow-boxes]").text).to include("Unsubscribe any time with one click.")
      expect(response.body).not_to include("buyer_email")
    end

    it "shows only the organization's box on a course of its own, or once either side switches the contractor's off" do
      own = create(:course_offering, production: create(:production, organization: venue, production_type: "course", name: "Improv 101"), price_cents: 0)
      registration = start(own)
      get my_course_checkout_show_path(code: own.short_code, token: registration.token)
      expect(doc.css("[data-follow-boxes] label").map { |box| box.text.squish }).to eq([ "Send me news from Stars & Garters" ])

      ContractMailingLists.set_offered_for_course!(list, offering, false)
      registration = start
      get my_course_checkout_show_path(code: offering.short_code, token: registration.token)
      expect(doc.css("[data-follow-boxes] label").size).to eq(1)

      ContractMailingLists.set_offered_for_course!(list, offering, true)
      ContractMailingLists.set_contractor_offers!(list, false)
      get my_course_checkout_show_path(code: offering.short_code, token: registration.token)
      expect(doc.css("[data-follow-boxes] label").size).to eq(1)
    end

    it "shows no boxes when the organization's checkout shows none" do
      TicketingProfile.for(venue).update!(follow_at_checkout: false)
      registration = start
      get my_course_checkout_show_path(code: offering.short_code, token: registration.token)
      expect(doc.at_css("[data-follow-boxes]")).to be_nil
    end
  end

  describe "registering" do
    before { sign_in_student }

    it "adds nobody until the registration is confirmed, then adds the student to the lists ticked, with the course" do
      registration = start
      expect(venue.followers).to be_empty

      expect { registration = register!(ticked: [ main, list ]) }.to have_enqueued_job(FollowCourseStudentJob)
      expect(registration).to be_confirmed
      expect(registration.follow_list_ids).to contain_exactly(main.id, list.id)
      FollowCourseStudentJob.perform_now(registration.id)

      follower = venue.followers.sole
      expect(follower).to have_attributes(email: student_user.email_address, name: "Jordan Avery")
      expect(follower.follower_sources.sole).to have_attributes(kind: "course", production_id: production.id, show_id: session_show.id,
                                                                course_registration_id: registration.id)
      expect(follower.follower_sources.sole.label).to eq("Course · Card Magic for Beginners · Dec 9")
      expect(main.followers).to include(follower)
      expect(list.followers).to include(follower)

      # Run twice, nothing doubles.
      FollowCourseStudentJob.perform_now(registration.id)
      expect(follower.follower_sources.count).to eq(1)
    end

    it "keeps the contractor's followers for the contractor's own organization, saying how they joined, with the address hidden" do
      registration = register!(ticked: [ list ])
      FollowCourseStudentJob.perform_now(registration.id)
      SharedFollowers.sync!(theirs)

      row = SharedFollowers.rows(list).sole
      expect(row.from).to eq("Registered for Card Magic for Beginners, Sunday, January 17")
      expect(row.email).not_to eq(student_user.email_address)
      expect(theirs.followers.pluck(:email)).to eq([ student_user.email_address ])
      expect(main.followers).to be_empty
    end

    it "records the course and joins nothing when every box is unticked, and never puts back someone who stopped following" do
      registration = register!(ticked: [])
      FollowCourseStudentJob.perform_now(registration.id)
      follower = venue.followers.sole
      expect(follower.consented_at).to be_nil
      expect(follower.mailing_list_memberships).to be_empty

      follower.unsubscribe!
      again = create(:course_offering, production: production, contract: contract, title: "Card Magic for Beginners", price_cents: 0)
      registration = register!(again, ticked: [ main, list ])
      FollowCourseStudentJob.perform_now(registration.id)
      expect(follower.reload.mailing_list_memberships).to be_empty
      expect(follower.follower_sources.count).to eq(2)
    end

    it "asks nothing of a student added by hand" do
      registration = create(:course_registration, course_offering: offering, person: student, user: student_user, channel: "manual", amount_cents: 0)
      FollowCourseStudentJob.perform_now(registration.id)
      expect(venue.followers).to be_empty
    end

    it "counts, for the contractor, how many of the people who registered online chose to follow" do
      expect(ContractMailingLists.course_follow_words(offering)).to be_nil
      registration = register!(ticked: [ list ])
      FollowCourseStudentJob.perform_now(registration.id)
      expect(ContractMailingLists.course_follow_words(offering)).to eq("The one person who registered online chose to follow Dan Example.")

      create(:course_registration, course_offering: offering, person: create(:person), channel: "online", amount_cents: 0, follow_list_ids: [ main.id ])
      create(:course_registration, course_offering: offering, person: create(:person), channel: "manual", amount_cents: 0)
      expect(ContractMailingLists.course_follow_words(offering)).to eq("1 of the 2 people who registered online chose to follow Dan Example.")
    end
  end
end
