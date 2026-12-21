# frozen_string_literal: true

require "rails_helper"

# A course's own public page, a place on its lists, and the organization's
# side of a waitlist (CoursePagesController, Manage::CourseWaitlistsController).
RSpec.describe "A course's page and its lists", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner, course_waitlist: true) }
  let(:course) { create(:production, organization: org, name: "Improv 101", production_type: "course") }
  let(:run) { create(:course_offering, production: course, title: "Improv 101", price_cents: 10_000, capacity: 1) }
  let!(:first_class) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: Time.zone.local(2027, 3, 16, 19, 0)) }

  before { travel_to Time.zone.local(2027, 2, 1, 12, 0) }

  def doc = Nokogiri::HTML(response.body)

  def sign_in_manager
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  describe "the public page" do
    it "shows who teaches the course, with the bio the registration page shows" do
      dan = create(:person, name: "Dan Feltey")
      row = run.course_offering_instructors.create!(person: dan)
      row.update!(bio: "Dan has taught sleight of hand for twenty years.")
      run.update!(show_individual_bios: true)

      get course_page_path(key: course.public_key)
      box = doc.at_css("[data-course-instructors]")
      expect(box.text.squish).to include("Instructor", "Dan Feltey", "Dan has taught sleight of hand for twenty years.")
      # Under the run's box, above the next run list.
      order = doc.css("[data-run], [data-course-instructors], [data-next-run-list]").map { |node| node.keys.find { |key| key.start_with?("data-") } }
      expect(order).to eq(%w[data-run data-course-instructors data-next-run-list])

      get my_course_entry_path(code: run.short_code)
      expect(doc.at_css("[data-course-instructors]").text.squish).to include("Dan Feltey", "Dan has taught sleight of hand for twenty years.")
    end

    it "lists a run's sessions, says only what they share, and names a date's own instructors" do
      dan = create(:person, name: "Dan Feltey")
      maya = create(:person, name: "Maya Ortiz")
      run.course_offering_instructors.create!(person: dan)
      place = first_class.location
      week_two = create(:show, production: course, course_offering: run, event_type: "class", location: place, date_and_time: Time.zone.local(2027, 3, 23, 19, 0))
      week_three = create(:show, production: course, course_offering: run, event_type: "class", location: place, date_and_time: Time.zone.local(2027, 3, 30, 19, 0))
      create(:show, production: course, course_offering: run, event_type: "class", location: place, date_and_time: Time.zone.local(2027, 4, 6, 19, 0), canceled: true)
      ShowInstructor.create!(show: week_two, person: dan, kind: "instructor")
      ShowInstructor.create!(show: week_two, person: maya, kind: "guest")

      get course_page_path(key: course.public_key)
      schedule = doc.at_css("[data-run='#{run.short_code}'] [data-run-schedule]")
      expect(schedule.at_css("h2").text.squish).to eq("Tuesdays at 7:00 PM, starting March 16, 2027")
      expect(schedule.css("[data-session-row]").map { |row| row.text.squish }).to eq(
        [ "1 Tuesday, March 16 7:00 PM", "2 Tuesday, March 23 7:00 PM With Dan Feltey and guest instructor Maya Ortiz", "3 Tuesday, March 30 7:00 PM" ]
      )
      # The place and the run's instructors are said once, under the heading.
      expect(schedule.css("[data-run-facts] li").map { |li| li.text.squish }).to eq([ place.name, "With Dan Feltey" ])

      week_three.update!(date_and_time: Time.zone.local(2027, 3, 30, 20, 30))
      get course_page_path(key: course.public_key)
      expect(doc.at_css("[data-run-schedule] h2").text.squish).to eq("Tuesdays, starting March 16, 2027")
      expect(doc.css("[data-session-row]").last.text.squish).to eq("3 Tuesday, March 30 8:30 PM")

      week_three.update!(date_and_time: Time.zone.local(2027, 4, 1, 19, 0))
      get course_page_path(key: course.public_key)
      expect(doc.at_css("[data-run-schedule] h2").text.squish).to eq("Starts Tuesday, March 16, 2027")

      # A session held somewhere else: each row names its place.
      elsewhere = create(:location, organization: org, name: "The Annex")
      week_two.update!(location: elsewhere)
      get course_page_path(key: course.public_key)
      expect(doc.css("[data-session-row]")[1].text.squish).to eq("2 Tuesday, March 23 7:00 PM The Annex · With Dan Feltey and guest instructor Maya Ortiz")
      expect(doc.css("[data-session-row]").first.text.squish).to eq("1 Tuesday, March 16 7:00 PM #{place.name}")
      expect(doc.css("[data-run-facts] li").map { |li| li.text.squish }).to eq([ "With Dan Feltey" ])
    end

    it "puts the subtitle with the course's name, and leaves out the seats left when the course switches that off" do
      run.update!(subtitle: "A crash course in saying yes.")
      get course_page_path(key: course.public_key)
      expect(doc.at_css("[data-course-subtitle]").text.squish).to eq("A crash course in saying yes.")
      card = doc.at_css("[data-run='#{run.short_code}']")
      expect(card.text).not_to include("A crash course in saying yes.")
      expect(card.at_css("[data-seats-left]").text.squish).to eq("1 seat left")

      CourseSetup.ensure!(course).update!(show_seats_left: false)
      get course_page_path(key: course.public_key)
      expect(doc.at_css("[data-run='#{run.short_code}']").text).not_to include("seat left")
      get my_course_entry_path(code: run.short_code)
      expect(response.body).not_to include("seat left")

      # A full run still says so.
      create(:course_registration, course_offering: run, status: "confirmed")
      get course_page_path(key: course.public_key)
      expect(doc.at_css("[data-run='#{run.short_code}']").text.squish).to include("Full")
    end

    it "shows each open run with what a student pays, and takes names for the next run" do
      get course_page_path(key: course.public_key)
      expect(response).to have_http_status(:ok)
      card = doc.at_css("[data-run='#{run.short_code}']")
      expect(card.at_css("[data-run-schedule] h2").text.squish).to eq("Tuesday, March 16, 2027")
      expect(card.css("[data-run-facts] li").map { |li| li.text.squish }).to eq([ "7:00 PM", first_class.location.name ])
      # All in until the organization chooses otherwise, and a tap on the price opens what it is made of.
      expect(card.at_css("[data-run-price] summary").text.squish).to eq("$103.81 incl. fees")
      expect(card.css("[data-price-breakdown] > div").map { |row| row.css("dt, dd").map(&:text).join(" ") }).to eq([ "Course $100.00", "Fees $3.81", "Total $103.81" ])
      expect(card.at_css("[data-run-price]").text.squish).to end_with("1 seat left Register")

      # Courses settings → Fees: before taxes and fees, the course's own price with what is added named.
      sign_in_manager
      patch manage_course_settings_fees_path, params: { course_fee_mode: "buyer", course_price_display: "base" }
      expect(org.reload.course_price_display).to eq("base")
      get manage_course_settings_section_path(section: "fees")
      expect(doc.at_css("[data-course-price-display] input[checked]")["value"]).to eq("base")
      get course_page_path(key: course.public_key)
      card = doc.at_css("[data-run='#{run.short_code}']")
      expect(card.at_css("[data-run-price] summary").text.squish).to eq("$100.00 + fees")
      expect(card.css("[data-price-breakdown] > div").last.text.squish).to eq("Total$103.81")
      # With the fees absorbed the price is the whole price: nothing to add, nothing to open.
      patch manage_course_settings_fees_path, params: { course_fee_mode: "org", course_price_display: "base" }
      get course_page_path(key: course.public_key)
      expect(doc.at_css("[data-run='#{run.short_code}'] [data-shown-price]").text.squish).to eq("$100.00")
      expect(doc.at_css("[data-run='#{run.short_code}'] [data-price-breakdown]")).to be_nil
      patch manage_course_settings_fees_path, params: { course_fee_mode: "buyer", course_price_display: "all_in" }
      get signout_path
      # A period's price says its last day beside what is added, and the price that comes after is set apart under it.
      CoursePricePeriod.create!(production: course, name: "Early bird", price_cents: 8_000, ends_days_before: 24)
      get course_page_path(key: course.public_key)
      panel = doc.at_css("[data-run='#{run.short_code}'] [data-run-price]")
      # The price with its note beside it, the last day on a line of its own,
      # and the price after in the same shape.
      expect(panel.at_css("[data-price-now]").text.squish).to start_with("Early bird $83.21 incl. fees")
      expect(panel.at_css("[data-price-terms]").text.squish).to eq("Through February 20")
      expect(panel.at_css("[data-later-price]").text.squish).to start_with("After February 20 $103.81 incl. fees")
      CoursePricePeriod.where(production: course).destroy_all
      # With a tax added on top, the words are a ticket's, and the breakdown names the tax.
      TicketTaxSetting.save!(org, kind: "courses", name: "Sales tax", percent: "8", mode: "added")
      get course_page_path(key: course.public_key)
      expect(doc.at_css("[data-run='#{run.short_code}'] [data-run-price] summary").text.squish).to end_with("incl. taxes & fees")
      expect(doc.css("[data-run='#{run.short_code}'] [data-price-breakdown] dt").map(&:text)).to eq([ "Course", "Sales tax 8%", "Fees", "Total" ])
      get course_page_path(key: course.public_key)
      card = doc.at_css("[data-run='#{run.short_code}']")
      expect(card.at_css("a")["href"]).to eq(my_course_entry_path(code: run.short_code))
      expect(doc.at_css("[data-next-run-list]").text.squish).to include("Can't make this run?", "Email me about the next run")

      post course_page_join_path(key: course.public_key), params: { name: "Dana Scully", email: "dana@example.com" }
      entry = CourseWaitlistEntry.sole
      expect(entry.attributes.slice("course_offering_id", "status")).to eq("course_offering_id" => nil, "status" => "waiting")
      expect(response).to redirect_to(course_place_path(token: entry.token))
      follow_redirect!
      expect(response.body).to include("Dana, you're on the list for the next run of Improv 101.", "We will email dana@example.com when its registration opens.", "Leave the list")
      expect(response.body).not_to include("data-turbo-confirm")

      # A bot's filled trap joins nothing.
      post course_page_join_path(key: course.public_key), params: { name: "Bot", email: "bot@example.com", website: "http://spam.example" }
      expect(CourseWaitlistEntry.count).to eq(1)

      delete course_place_path(token: entry.token)
      expect(entry.reload.status).to eq("removed")
    end

    it "offers a full run's waitlist, and stays up with no run open" do
      create(:course_registration, course_offering: run)
      get course_page_path(key: course.public_key)
      card = doc.at_css("[data-run='#{run.short_code}']")
      expect(card.text.squish).to include("Full", "This run is full. Join the waitlist", "we will email you and hold it for 24 hours")
      post course_page_join_path(key: course.public_key), params: { run: run.short_code, name: "Dana Scully", email: "dana@example.com" }
      entry = CourseWaitlistEntry.sole
      expect(entry.course_offering).to eq(run)
      follow_redirect!
      expect(response.body).to include("Dana, you're on the waitlist for Improv 101.", "You are next in line.")

      run.update!(status: :closed)
      get course_page_path(key: course.public_key)
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("[data-no-runs]").text.squish).to eq("No run of Improv 101 is open for registration right now.")
      expect(doc.at_css("[data-next-run-list]").text.squish).to include("Hear about the next run")

      # A run's own links land on the course's page once the run is not open.
      get "/c/#{run.short_code}"
      expect(response).to redirect_to(course_page_path(key: course.public_key))
      get my_course_entry_path(code: run.short_code)
      expect(response).to redirect_to(course_page_path(key: course.public_key))
      get my_course_inactive_path(code: run.short_code)
      expect(response).to redirect_to(course_page_path(key: course.public_key))
    end

    it "lets the person a seat is held for register in it from their link, though the run is full to everyone else" do
      registration = create(:course_registration, course_offering: run)
      entry = CourseWaitlist.join!(course, offering: run, name: "Dana Scully", email: "dana@example.com")
      registration.update!(status: "cancelled")
      CourseWaitlist.sweep!(run)
      expect(entry.reload).to be_offered

      get my_course_entry_path(code: run.short_code)
      expect(response.body).to include("This course is full")

      get course_place_path(token: entry.token)
      expect(response.body).to include("A seat in Improv 101 is held for you.", "Tuesday, February 2 at 12:00 PM", "Register now", "Pass this seat on")
      get my_course_entry_path(code: run.short_code)
      expect(response.body).not_to include("This course is full")

      # Signed in with another email address, the link they followed still lets them in.
      user = create(:user, password: password)
      create(:person, user: user, email: user.email_address)
      post handle_signin_path, params: { email_address: user.email_address, password: password }
      get course_place_path(token: entry.token)
      post my_course_checkout_path(code: run.short_code)
      held = run.course_registrations.pending.sole
      expect(response).to redirect_to(my_course_checkout_show_path(code: run.short_code, token: held.token))
      expect(entry.reload.attributes.slice("status", "course_registration_id")).to eq("status" => "claimed", "course_registration_id" => held.id)
    end
  end

  describe "the organization's side" do
    before { sign_in_manager }

    it "shows the run's waitlist with who is next, offers a seat by hand, and removes someone through an in-page window" do
      org.update!(course_waitlist_offers: "by_hand")
      registration = create(:course_registration, course_offering: run)
      dana = CourseWaitlist.join!(course, offering: run, name: "Dana Scully", email: "dana@example.com")
      fox = CourseWaitlist.join!(course, offering: run, name: "Fox Mulder", email: "fox@example.com")

      get manage_course_offering_path(run)
      expect(doc.at_css("[data-run-sections]").text.squish).to include("Waitlist 2")
      get manage_course_offering_waitlist_path(run)
      list = doc.at_css("[data-run-waitlist]")
      expect(list.text.squish).to include("Waitlist", "You offer a seat that comes back to whoever you choose.", "1 Dana Scully", "2 Fox Mulder", "Waiting", "Remove from the list")
      expect(list.text).not_to include("Offer a seat")
      expect(response.body).not_to include("data-turbo-confirm")

      post manage_course_waitlist_offer_path(token: fox.token)
      expect(flash[:alert]).to eq("This run has no seat to offer. Add seats, or wait for one to come back.")
      registration.update!(status: "refunded")
      get manage_course_offering_waitlist_path(run)
      expect(doc.at_css("[data-run-waitlist]").text).to include("Offer a seat")
      post manage_course_waitlist_offer_path(token: fox.token)
      expect(flash[:notice]).to eq("Fox Mulder is offered a seat, held for 24 hours. We emailed fox@example.com.")
      expect(fox.reload).to be_offered

      delete manage_course_waitlist_entry_path(token: dana.token)
      expect(flash[:notice]).to eq("Dana Scully is off the list.")
      expect(dana.reload.status).to eq("removed")
    end

    it "opens a run to the next run list one of three ways, after one confirming window" do
      CourseWaitlist.join!(course, name: "Dana Scully", email: "dana@example.com")
      CourseWaitlist.join!(course, name: "Fox Mulder", email: "fox@example.com")
      get manage_course_offering_waitlist_path(run)
      box = doc.at_css("[data-open-to-list]")
      expect(box.text.squish).to include("2 people are on Improv 101's next run list", "Email everyone on the list", "Give the list a head start", "Offer seats in line",
                                         "The first 1 person is each offered a seat", "Open this run to the list")
      expect(doc.text.squish).to include("Open this run to the list?", "We will email the 2 people on Improv 101's next run list about Improv 101.")

      post manage_course_offering_open_to_list_path(run), params: { way: "head_start", days: "" }
      expect(flash[:alert]).to eq("Enter how many days of head start the list gets.")
      post manage_course_offering_open_to_list_path(run), params: { way: "head_start", days: "5" }
      expect(flash[:notice]).to eq("2 people on the next run list can register now, 5 days before everyone else. We emailed them.")
      expect(run.reload.head_start_until).to eq(5.days.from_now)
      get manage_course_offering_waitlist_path(run)
      expect(doc.at_css("[data-open-to-list]")).to be_nil
      expect(doc.at_css("[data-run-waitlist]").text.squish).to include("People on the list can register now. Registration opens to everyone on Saturday, February 6.", "Notified that registration is open")
    end

    it "sets the waitlist in Courses settings and for one course, and lists the course's next run list on its page" do
      get manage_course_settings_section_path(section: "waitlists")
      expect(response.body).to include("A full run takes a waitlist", "Is offered in line", "Is offered by you", "An offer holds its seat for")
      patch manage_course_settings_waitlists_path, params: { course_waitlist: "1", course_waitlist_offers: "by_hand", course_waitlist_hold_hours: "48" }
      expect(org.reload.attributes.slice("course_waitlist", "course_waitlist_offers", "course_waitlist_hold_hours")).to eq("course_waitlist" => true, "course_waitlist_offers" => "by_hand", "course_waitlist_hold_hours" => 48)
      patch manage_course_settings_waitlists_path, params: { course_waitlist: "1", course_waitlist_offers: "in_line", course_waitlist_hold_hours: "0" }
      expect(flash[:alert]).to eq("Enter how many hours an offer holds a seat, from 1 to 336.")

      entry = CourseWaitlist.join!(course, name: "Dana Scully", email: "dana@example.com")
      get manage_course_setup_path(course, section: "waitlist")
      expect(doc.at_css("[data-settings-card='course-waitlist']").text.squish).to include("Override Courses settings' waitlist for Improv 101")
      get manage_course_setup_path(course, section: "next_run_list")
      expect(doc.at_css("[data-settings-card='course-next-run-list']").text.squish).to include("/course/#{course.public_key}", "Dana Scully", "dana@example.com", "Remove")

      patch manage_course_setup_path(course), params: { card: "waitlist", own_waitlist: "1", waitlist: "1", waitlist_offers: "in_line", waitlist_hold_hours: "12" }
      expect(CourseWaitlist.settings(course.reload).to_h).to eq(on: true, offers: "in_line", hold_hours: 12, own: true)
      patch manage_course_setup_path(course), params: { card: "waitlist", own_waitlist: "0" }
      expect(CourseWaitlist.settings(course.reload).to_h).to eq(on: true, offers: "by_hand", hold_hours: 48, own: false)

      delete manage_course_waitlist_entry_path(token: entry.token)
      expect(response).to redirect_to(manage_course_setup_path(course, section: "next_run_list"))
      expect(entry.reload.status).to eq("removed")
    end

    it "keeps another organization's list out of reach" do
      theirs = CourseWaitlist.join!(create(:production, organization: create(:organization), production_type: "course"), name: "Dana", email: "dana@example.com")
      delete manage_course_waitlist_entry_path(token: theirs.token)
      expect(response).to have_http_status(:not_found)
      expect(theirs.reload).to be_waiting
    end
  end
end
