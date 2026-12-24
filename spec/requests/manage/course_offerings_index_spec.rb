# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Manage::CourseOfferings index payouts overview", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, production_type: "course") }
  let!(:offering) { create(:course_offering, production: production, price_cents: 4000) }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "surfaces a course with revenue as awaiting payout, linking to its payout page" do
    create(:course_registration, course_offering: offering, amount_cents: 4000, status: "confirmed")

    get manage_course_offerings_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Awaiting payout")
    expect(response.body).to include("Runs awaiting payout")
    expect(response.body).to include(manage_course_offering_payout_path(offering))
    expect(response.body).to include("Set up your bank")
  end

  # Tim, 2026-12-24: a run starting in January was listed weeks before it
  # met. "It shouldn't be doing the payout until it's completed."
  it "does not list a run with a session still to come, then lists it once the last session is over" do
    create(:course_registration, course_offering: offering, amount_cents: 4000, status: "confirmed")
    create(:show, production: production, course_offering_id: offering.id, event_type: "class", date_and_time: 3.days.ago)
    create(:show, production: production, course_offering_id: offering.id, event_type: "class", date_and_time: 4.days.from_now)

    get manage_course_offerings_path
    expect(response.body).not_to include("Runs awaiting payout")

    travel_to 5.days.from_now do
      get manage_course_offerings_path
      expect(response.body).to include("Runs awaiting payout", manage_course_offering_payout_path(offering))
    end
  end

  it "does not list a course with no revenue as awaiting payout" do
    get manage_course_offerings_path

    expect(response.body).not_to include("Runs awaiting payout")
  end

  it "excludes completed runs from Active and shows them as Completed" do
    offering.update!(status: :open)
    create(:course_offering, production: production, status: :completed)

    get manage_course_offerings_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Completed")       # badge renders
    expect(CourseOffering.active).to contain_exactly(offering) # completed excluded from active
  end

  it "does not list a course whose payout is marked paid (e.g. settled offline)" do
    create(:course_registration, course_offering: offering, amount_cents: 4000, status: "confirmed")
    CourseOfferingPayout.create!(course_offering: offering, status: "paid", paid_at: Time.current)

    get manage_course_offerings_path

    expect(response.body).not_to include("Runs awaiting payout")
  end

  it "lists one card per course with a row for each of its runs, called by when it starts" do
    course = create(:production, organization: org, name: "Card Magic for Beginners", production_type: "course")
    winter = create(:course_offering, production: course, title: "Card Magic for Beginners", price_cents: 4_500)
    create(:show, production: course, course_offering: winter, event_type: "class", date_and_time: 1.month.from_now.change(hour: 19))
    spring = create(:course_offering, production: course, title: "Card Magic for Beginners", price_cents: 7_500, own_prices: true)
    create(:show, production: course, course_offering: spring, event_type: "class", date_and_time: 3.months.from_now.change(hour: 19))
    never = create(:course_offering, production: course, title: "Card Magic for Beginners")

    get manage_course_offerings_path
    card = Nokogiri::HTML(response.body).at_css("[data-course='#{course.id}']")
    expect(card.css("h2").map { |h| h.text.squish }).to eq([ "Card Magic for Beginners" ])
    expect(card.text.squish).to include("3 runs", "Course settings", "Add a run", "Public page")
    expect(card.css("a").map { |a| a["href"] }).to include(manage_course_setup_path(course), manage_new_course_run_path(course_id: course.id), course_page_path(key: course.public_key))
    rows = card.css("[data-course-run]")
    expect(rows.map { |row| row["data-course-run"].to_i }).to eq([ never.id, spring.id, winter.id ])
    expect(rows[2].text.squish).to include("Run starting #{1.month.from_now.strftime('%B %-d, %Y')}", "1 session")
    expect(rows[1].text.squish).to include("This run's own price", "$75")
    expect(rows[0].text.squish).to include("Run with no sessions yet")
    expect(rows.map { |row| row.text }.join).not_to include("Card Magic for Beginners")
  end

  it "leads with a module hub header instead of top-nav links" do
    get manage_course_offerings_path

    # The hub's entry points, as action cards with descriptions: Reports,
    # and Settings last, on the right, by those names (Tim, 2026-12-09).
    expect(response.body).to include("Add a Course")
    cards = Nokogiri::HTML(response.body).css("a[href]").map { |a| a["href"] } & [ manage_new_course_run_path, manage_course_sales_by_date_path, manage_course_settings_path ]
    expect(cards).to eq([ manage_new_course_run_path, manage_course_sales_by_date_path, manage_course_settings_path ])
    labels = Nokogiri::HTML(response.body).css("a[href='#{manage_course_sales_by_date_path}'], a[href='#{manage_course_settings_path}']").map { |a| a.text.squish }
    expect(labels).to include(a_string_starting_with("Reports"), a_string_starting_with("Settings"))
    # The old pink top-nav link label is gone.
    expect(response.body).not_to include("Payout Settings")
  end
end
