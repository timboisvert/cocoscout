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

  let(:password) { "Password123!" }
  let!(:owner) { create(:user, password: password) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars & Garters") }
  # The course's producer, under contract.
  let!(:producer_user) { create(:user, password: password) }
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

  def list = venue.contractor_boxes.find_by(contractor: contractor)
  def main = MailingList.main_for!(venue)
  def theirs = ContractConnection.connected.find_by!(contract: contract).linked_organization
  def doc = Nokogiri::HTML(response.body)

  describe "the list" do
    it "is made when a run under the contract opens, and the contractor's side is notified in a course's words" do
      expect(list).to have_attributes(name: "Dan Example", shared_with_contractor: true, contractor_offers: true)
      expect(MailingList.for_course(offering).map(&:box_words)).to eq([ "Send me news from Stars & Garters", "Send me news about upcoming Dan Example shows" ])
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

      expect(venue.contractor_boxes.find_by(contractor: other)).to be_nil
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
                                                          "Send me news about upcoming Dan Example shows" ])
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

  describe "the organization's side" do
    before do
      create(:person, user: owner).tap { |one| owner.update!(default_person: one) }
      create(:organization_role, :manager, user: owner, organization: venue)
      post handle_signin_path, params: { email_address: owner.email_address, password: password }
    end

    it "lists the boxes on the course's page, with the contractor's from the contract and never as an instructor" do
      get manage_edit_course_offering_path(offering)
      card = doc.at_css("[data-course-boxes]")
      expect(card.css("[data-box]").map { |row| row.text.squish }).to match([
        a_string_including("\"Send me news from Stars & Garters\"", "Your main list", "On every course"),
        a_string_including("\"Send me news about upcoming Dan Example shows\"", "From your contract with Dan Example", "Change text")
      ])
      expect(card.at_css("[data-box='#{list.id}']")["data-box-offered"]).to eq("true")
      expect(card.text).to include("Every box starts ticked.")
      expect(card.text).not_to match(/teacher|instructor|Change the words/i)
      expect(card.at_css("[data-course-boxes-off]")).to be_nil
    end

    it "switches the contractor's box off for the run and on again, notifying the contractor's side" do
      patch manage_course_offering_box_path(offering, list), params: { offered: "0" }
      expect(response).to redirect_to(manage_edit_course_offering_path(offering, tab: 5))
      expect(flash[:notice]).to eq("The sign-up page no longer offers Dan Example's mailing list. Nobody was taken off the list, and Dan Example is notified.")
      expect(contract.reload.offers_mailing_list).to be(false)
      expect(MailingList.for_course(offering.reload)).to eq([ main ])
      expect(producer_user.notifications.where(kind: "mailing_list_seller_off").count).to eq(1)

      get manage_edit_course_offering_path(offering)
      expect(doc.at_css("[data-box='#{list.id}']")["data-box-offered"]).to eq("false")
      expect(doc.at_css("[data-box='#{list.id}']").text).to include("Switched off for this course")

      patch manage_course_offering_box_path(offering, list), params: { offered: "1" }
      expect(MailingList.for_course(offering.reload)).to eq([ main, list ])
      expect(producer_user.notifications.where(kind: "mailing_list_seller_on").count).to eq(1)
    end

    it "says when the sign-up page shows no boxes, and refuses a list that isn't the run's" do
      TicketingProfile.for(venue).update!(follow_at_checkout: false)
      get manage_edit_course_offering_path(offering)
      expect(doc.at_css("[data-course-boxes-off]").text.squish).to include("The sign-up page doesn't show the boxes at the moment")

      patch manage_course_offering_box_path(offering, main), params: { offered: "0" }
      expect(flash[:alert]).to eq("That list isn't on this course's sign-up page.")
      expect(contract.reload.offers_mailing_list).to be(true)
    end

    it "states the fact on the contract, with the way to the course" do
      get manage_contract_path(contract)
      row = doc.at_css("[data-contract-mailing-list-row]")
      expect(row.text.squish).to include("Mailing list at sign-up", "Offered", "Change it on the course")
      expect(row.at_css("a")["href"]).to eq(manage_course_offering_path(offering))
      expect(doc.at_css("[data-contract-ticket-page-row]").text.squish).to include("ticket page", "Lists this course, with a button to your sign-up page.")
    end
  end

  describe "the course producer's side" do
    before do
      sign_in_student
      registration = register!(ticked: [ list ])
      FollowCourseStudentJob.perform_now(registration.id)
      # Whoever ticks the box is fed to the producer's organization (a job in real use).
      SharedFollowers.sync_list!(list)
      get signout_path
      post handle_signin_path, params: { email_address: producer_user.email_address, password: password }
      get manage_welcome_path
    end

    it "speaks of sign-up pages and students in Newsletters, and never of a teacher" do
      get manage_newsletter_followers_path
      expect(response).to have_http_status(:ok)
      section = doc.at_css("[data-from-ticket-sales]")
      expect(section.text.squish).to include("On other organizations' sign-up pages",
                                             "Organizations that take registrations for your courses offer your mailing list on their sign-up pages.",
                                             "Stars & Garters, for Card Magic for Beginners", "What students see.", "Change text")
      expect(section.at_css("[data-seller-list]")["data-box-showing"]).to eq("true")
      expect(doc.at_css("[data-followers]").text).to include("Joined through Stars & Garters")
      expect(doc.text.squish).to include("People who register for Card Magic for Beginners with Stars & Garters will no longer see your box.")
      words = doc.tap { |page| page.css("script").remove }.text
      expect(words).not_to match(/teacher|instructor|Change the words|From ticket sales/i)
    end

    it "says the organization switched the box off, never that there is no live contract" do
      ContractMailingLists.set_offered_for_course!(list, offering, false)
      get manage_newsletter_followers_path
      expect(doc.at_css("[data-seller-list]").text.squish).to include("Stars & Garters switched this off, so your box isn't offered. Your followers stay.")
      expect(doc.text).not_to include("no live contract")
    end

    it "counts the people who chose to follow on the course's own page" do
      get manage_course_with_you_path(offering)
      expect(response).to have_http_status(:ok)
      line = doc.at_css("[data-course-follows]")
      expect(line.text.squish).to include("The one person who registered online chose to follow", "See your followers")
      expect(line.at_css("a")["href"]).to eq(manage_newsletter_followers_path)
    end
  end
end
