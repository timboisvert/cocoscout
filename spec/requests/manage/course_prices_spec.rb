# frozen_string_literal: true

require "rails_helper"

# The course's prices and seats page, a run's Prices and seats tab, and the
# windows that add, change, and remove a price for a period.
RSpec.describe "Course prices and seats (manage)", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:course) { create(:production, organization: org, name: "Improv 101", production_type: "course") }
  let(:run) { create(:course_offering, production: course, title: "Improv 101", price_cents: 29_900, capacity: 12) }
  let!(:first_class) { create(:show, production: course, course_offering: run, event_type: "class", date_and_time: Time.zone.local(2027, 3, 16, 19, 0)) }

  before do
    travel_to Time.zone.local(2027, 2, 1, 12, 0)
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def doc = Nokogiri::HTML(response.body)

  # A second run that has not finished: with it, each run has a course above
  # it to differ from, and the pages say which level they are.
  def another_run = create(:course_offering, production: course, title: "Improv 101", price_cents: 29_900, capacity: 12)

  it "shows the course's regular price, its periods with what the student pays, its seats, its fees, and its runs" do
    another_run
    CourseSetup.ensure!(course)
    CoursePricePeriod.create!(production: course, name: "Early bird", price_cents: 24_900, ends_days_before: 14)
    # Each of the course's settings is its own page, listed down the left,
    # under a bar that says these are the course's, not one run's.
    get manage_course_setup_path(course)
    expect(response).to have_http_status(:ok)
    # Courses / the course / Settings, as ticketing's settings pages are written.
    expect(doc.at_css("title").text).to include("Improv 101 · Course settings")
    expect(doc.css("a[href='#{manage_course_offerings_path(anchor: "course-#{course.id}")}']").map { |a| a.text.squish }).to include("Improv 101")
    get manage_edit_course_offering_path(run)
    expect(doc.css("a[href='#{manage_course_offering_path(run)}']").map { |a| a.text.squish }).to include("Run starting March 16, 2027")
    expect(doc.css("a[href='#{manage_course_offerings_path(anchor: "course-#{course.id}")}']").map { |a| a.text.squish }).to include("Improv 101")
    get manage_course_setup_path(course)
    # Runs first, and the rest under headings (Tim, 2026-12-10). The page opens on Runs.
    expect(doc.css("[data-settings-tabs] a").map { |a| a.text.squish }).to eq([ "Runs", "Instructors", "Regular price", "Prices by period", "Fees", "Payouts", "Seats", "Approval", "Waitlist", "Next run list" ])
    expect(doc.css("[data-settings-tabs] h3").map { |h| h.text.squish }).to eq([ "The course", "Money", "Registration" ])
    expect(doc.at_css("[data-settings-card='course-runs']")).to be_present
    get manage_course_setup_path(course, section: "price")
    expect(doc.at_css("[data-settings-banner]").text.squish).to include("Settings for every run of Improv 101.", "Each run uses them unless it has its own.", "To change one run only, choose it under Runs.")
    expect(doc.at_css("[data-settings-card='course-price']").text.squish).to include("Regular price")
    expect(doc.at_css("[data-settings-card='course-periods']")).to be_nil
    get manage_course_setup_path(course, section: "seats")
    expect(doc.at_css("[data-settings-card='course-spots']").text.squish).to include("Limit the seats in each run")
    get manage_course_setup_path(course, section: "periods")
    periods = doc.at_css("[data-settings-card='course-periods']").text.squish
    # The course's period says its rule, then the day that is for each run that uses it.
    expect(periods).to include("Early bird", "Ends 14 days before each run's first session", "Tuesday, March 2 for the run starting March 16, 2027",
                               "$249.00", "The student pays $257.26", "Regular price", "Every other day", "$299.00", "The student pays $308.75", "Add a price for a period")
    # The window to add one asks for days before the first session, 28 to start, and has no date to choose.
    window = doc.at_css("#course-#{course.id}-new_ends_days_before")
    expect(window["value"]).to eq("28")
    expect(doc.at_css("#course-#{course.id}-new_ends_on")).to be_nil
    expect(doc.at_css("#course-#{course.id}-new_starts_on")).to be_nil
    expect(window.ancestors("form").first.at_css("[data-period-lands]").text.squish).to eq("For this run, that is Tuesday, February 16.")
    get manage_course_setup_path(course, section: "fees")
    expect(doc.at_css("[data-settings-card='course-fees']").text.squish).to include("Override Courses settings' fees for Improv 101", "Students pay the fees")
    get manage_course_setup_path(course, section: "runs")
    expect(doc.at_css("[data-settings-card='course-runs']").text.squish).to include("Run starting March 16, 2027", "The course's prices", "The course's seats", "The course's instructors", "Run settings", "$249.00", "Early bird through Mar 2")
    expect(response.body).not_to include("turbo_confirm", "data-turbo-confirm")
  end

  # Tim, 2026-12-10: "if a course has only one run ... you don't show all
  # the override stuff, right?"
  it "shows the only run of a course no override lines, and saves what it enters for the course" do
    setup = CourseSetup.ensure!(course)
    CoursePricePeriod.create!(production: course, name: "Early bird", price_cents: 24_900, ends_days_before: 14)
    finished = create(:course_offering, production: course, title: "Improv 101", price_cents: 19_900, capacity: 10, status: "completed", own_prices: true)
    expect(run.only_run?).to be(true)
    expect(finished.only_run?).to be(false)

    get manage_edit_course_offering_path(run, tab: 3)
    expect(doc.at_css("[data-run-level]")).to be_nil
    %w[prices spots fees].each do |card|
      box = doc.at_css("[data-run-card='#{card}']")
      expect(box.at_css("[data-override-line]")).to be_nil
      expect(box.text).not_to include("Override")
      expect(box.css("fieldset[disabled]")).to be_empty
    end
    periods = doc.at_css("[data-run-card='periods']").text.squish
    expect(periods).to include("Early bird", "Through Tuesday, March 2", "Add a price for a period")
    expect(periods).not_to include("These are Improv 101's", "Change Improv 101's prices")

    patch manage_course_offering_path(run), params: { tab: "3", course_offering: { course_prices: "1", price_dollars: "275", course_capacity: "1", limit_spots: "1", capacity: "8",
                                                                                 course_fees: "1", fee_mode: "org" } }
    expect(response).to redirect_to(manage_edit_course_offering_path(run, tab: 3))
    expect(run.reload.attributes.slice("own_prices", "price_cents", "own_capacity", "capacity", "fee_mode"))
      .to eq("own_prices" => false, "price_cents" => 27_500, "own_capacity" => false, "capacity" => 8, "fee_mode" => nil)
    expect(setup.reload.attributes.slice("price_cents", "capacity", "fee_mode")).to eq("price_cents" => 27_500, "capacity" => 8, "fee_mode" => "org")
    expect(run.effective_fee_mode).to eq("org")
    expect(finished.reload.price_cents).to eq(19_900)

    # A price for a period added there is the course's, and the page comes back to the run.
    post manage_course_price_periods_path(production_id: course.id, from_run: run.id), params: { period: { name: "Last week", price_dollars: "310", ends: "days", ends_days_before: "0", starts_on: "2027-03-09" } }
    expect(response).to redirect_to(manage_edit_course_offering_path(run, tab: 3))
    expect(CoursePricePeriod.of_course(course.id).pluck(:name)).to contain_exactly("Early bird", "Last week")
    expect(run.price_periods).to be_empty

    # The course's own pages say nothing about levels either.
    get manage_course_setup_path(course)
    expect(doc.at_css("[data-settings-banner]")).to be_nil
    get manage_course_setup_path(course, section: "runs")
    expect(doc.at_css("[data-settings-card='course-runs']").text).not_to include("The course's prices")

    # A second run brings the levels back, on the run and on the course.
    another_run
    get manage_edit_course_offering_path(run, tab: 3)
    expect(doc.at_css("[data-run-level]").text.squish).to include("Settings for the run starting March 16, 2027 only.")
    expect(doc.at_css("[data-run-card='prices']").text.squish).to include("Override the course's prices for this run")
    patch manage_course_offering_path(run), params: { tab: "3", course_offering: { course_prices: "1", price_dollars: "1" } }
    expect(setup.reload.price_cents).to eq(27_500)
  end

  it "keeps the switch on a setting the only run has its own value for" do
    CourseSetup.ensure!(course)
    run.update!(own_prices: true, price_cents: 25_000)
    get manage_edit_course_offering_path(run, tab: 3)
    expect(doc.at_css("[data-run-level]")).to be_present
    expect(doc.at_css("[data-run-card='prices']").text.squish).to include("Override the course's prices for this run")
    expect(doc.at_css("[data-run-card='spots']").text).not_to include("Override")
  end

  it "opens the course's page and a run's prices tab for an organization that taxes its courses" do
    TicketTaxSetting.save!(org, kind: "courses", name: "Sales tax", percent: "10.25", mode: "added")
    get manage_course_setup_path(course, section: "price")
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-settings-card='course-price'] [data-controller='fee-calculator']")["data-fee-calculator-tax-bps-value"]).to eq("1025")
    get manage_edit_course_offering_path(run, tab: 3)
    expect(response).to have_http_status(:ok)
  end

  it "takes seats and approval from Courses settings, unless the course has its own" do
    # The course was set up with 12 seats, which Courses settings do not have: its own.
    setup = CourseSetup.ensure!(course)
    expect(setup.reload.own_seats?).to be(true)
    get manage_course_setup_path(course, section: "seats")
    card = doc.at_css("[data-settings-card='course-spots']")
    expect(card.at_css("[data-override-line]").text.squish).to eq("Override Courses settings' seats for Improv 101")
    expect(card.at_css("#course_own_seats")["checked"]).to be_present
    expect(card.at_css("#course_capacity")["value"]).to eq("12")

    # Courses settings' seats: every course without its own takes them, and this one keeps its 12.
    get manage_course_settings_section_path(section: "seats")
    expect(doc.at_css("[data-settings-card='courses-seats']").text.squish).to include("Limit the seats in each run", "Show students how many seats are left")
    patch manage_course_settings_seats_path, params: { limit_spots: "1", capacity: "10", show_seats_left: "0" }
    expect(flash[:notice]).to eq("Saved. Each run has 10 seats, unless its course or the run has its own.")
    expect(org.reload.attributes.slice("course_capacity", "course_show_seats_left")).to eq("course_capacity" => 10, "course_show_seats_left" => false)
    expect(run.reload.capacity).to eq(12)
    expect(run.seats_left_shown?).to be(true)

    # The override switched off: the course and its run take Courses settings'.
    patch manage_course_setup_path(course), params: { card: "spots", own_seats: "0" }
    expect(flash[:notice]).to eq("Saved. Improv 101 uses Courses settings' seats.")
    expect(setup.reload.attributes.slice("own_seats", "capacity")).to eq("own_seats" => false, "capacity" => 10)
    expect(run.reload.capacity).to eq(10)
    expect(run.seats_left_shown?).to be(false)
    get manage_course_setup_path(course, section: "seats")
    expect(doc.at_css("#course_own_seats")["checked"]).to be_nil
    expect(doc.at_css("#course_capacity")["value"]).to eq("10")
    patch manage_course_settings_seats_path, params: { limit_spots: "1", capacity: "14", show_seats_left: "1" }
    expect(run.reload.capacity).to eq(14)
    patch manage_course_settings_seats_path, params: { limit_spots: "0" }
    expect(flash[:notice]).to eq("Saved. Runs have no limit, unless a course or a run has its own.")
    expect(run.reload.capacity).to be_nil
    patch manage_course_settings_seats_path, params: { limit_spots: "1", capacity: "" }
    expect(flash[:alert]).to eq("Enter how many seats each run has.")

    # Approval: off in Courses settings and on for this course, then the same as Courses settings.
    expect(run.approval_required?).to be(false)
    patch manage_course_settings_approval_path, params: { approval_required: "1" }
    expect(flash[:notice]).to eq("Saved. Each registration waits for your approval, unless a course has its own setting.")
    expect(run.reload.approval_required?).to be(true)
    patch manage_course_setup_path(course), params: { card: "approval", own_approval: "1", approval_required: "0" }
    expect(setup.reload.own_approval?).to be(true)
    expect(run.reload.approval_required?).to be(false)
    get manage_course_setup_path(course, section: "approval")
    expect(doc.at_css("[data-settings-card='course-approval'] [data-override-line]").text.squish).to eq("Override Courses settings' approval for Improv 101")
    patch manage_course_setup_path(course), params: { card: "approval", own_approval: "0" }
    expect(flash[:notice]).to eq("Saved. Improv 101 uses Courses settings' approval.")
    expect(run.reload.approval_required?).to be(true)
    get manage_course_settings_section_path(section: "approval")
    expect(doc.at_css("#courses_approval_required")["checked"]).to be_present
  end

  it "saves the course's price, seats, and fees, and every run without its own takes them" do
    patch manage_course_setup_path(course), params: { card: "price", price_dollars: "325" }
    expect(flash[:notice]).to eq("Saved. Every run that uses this course's prices costs $325.00.")
    expect(run.reload.price_cents).to eq(32_500)

    patch manage_course_setup_path(course), params: { card: "spots", limit_spots: "1", capacity: "16" }
    expect(run.reload.capacity).to eq(16)
    # Whether students see how many seats are left is the course's choice, shown until it is switched off.
    expect(run.seats_left_shown?).to be(true)
    patch manage_course_setup_path(course), params: { card: "spots", limit_spots: "1", capacity: "16", show_seats_left: "0" }
    expect(run.reload.seats_left_shown?).to be(false)
    get manage_course_setup_path(course, section: "seats")
    expect(doc.at_css("[data-show-seats-left]").text.squish).to include("Show students how many seats are left")
    expect(doc.at_css("#course_show_seats_left")["checked"]).to be_nil
    patch manage_course_setup_path(course), params: { card: "spots", limit_spots: "1", capacity: "16", show_seats_left: "1" }
    expect(run.reload.seats_left_shown?).to be(true)
    patch manage_course_setup_path(course), params: { card: "spots", limit_spots: "0" }
    expect(run.reload.capacity).to be_nil
    patch manage_course_setup_path(course), params: { card: "spots", limit_spots: "1", capacity: "" }
    expect(flash[:alert]).to eq("Enter how many seats each run has.")

    patch manage_course_setup_path(course), params: { card: "fees", own_fees: "1", fee_mode: "org" }
    expect(run.reload.effective_fee_mode).to eq("org")
    patch manage_course_setup_path(course), params: { card: "fees", own_fees: "0" }
    expect(run.reload.effective_fee_mode).to eq("buyer")
  end

  it "saves a course's period in days before the first session, whatever date is sent" do
    post manage_course_price_periods_path(production_id: course.id), params: { period: { name: "Early bird", price_dollars: "249", ends: "date", ends_on: "2027-03-02" } }
    expect(flash[:alert]).to eq("Enter how many days before the first session this price ends.")
    post manage_course_price_periods_path(production_id: course.id),
         params: { period: { name: "Early bird", price_dollars: "249", starts_on: "2027-02-01", ends: "date", ends_on: "2027-03-02", ends_days_before: "28" } }
    expect(flash[:notice]).to eq("Early bird saved.")
    expect(CoursePricePeriod.of_course(course.id).sole.attributes.slice("starts_on", "ends_on", "ends_days_before")).to eq("starts_on" => nil, "ends_on" => nil, "ends_days_before" => 28)
    post manage_course_price_periods_path(production_id: course.id), params: { period: { name: "Late", price_dollars: "279", ends_days_before: "28" } }
    expect(flash[:alert]).to eq("Early bird already ends on that day. Two prices can't end on the same day.")
    post manage_course_price_periods_path(production_id: course.id), params: { period: { name: "Late", price_dollars: "279", ends_days_before: "7" } }
    expect(flash[:notice]).to eq("Late saved.")
  end

  it "adds a period to a run's own prices, asks before splitting another, changes one, and removes one" do
    run.update!(own_prices: true)
    post manage_course_price_periods_path(run_id: run.id),
         params: { period: { name: "Early bird", price_dollars: "249", starts_on: "2027-02-01", ends: "date", ends_on: "2027-03-02" } }
    expect(flash[:notice]).to eq("Early bird saved.")
    early = run.price_periods.sole

    inside = { name: "Flash sale", price_dollars: "199", starts_on: "2027-02-10", ends: "date", ends_on: "2027-02-12" }
    post manage_course_price_periods_path(run_id: run.id), params: { period: inside }
    expect(CoursePricePeriod.count).to eq(1)
    follow_redirect!
    confirm = doc.at_css("[data-split-confirm]")
    expect(confirm.text.squish).to include("Early bird covers these days. Adding this price splits it in two", "Split it and add this price", "Cancel")
    fields = confirm.css("input[type=hidden]").to_h { |input| [ input["name"], input["value"] ] }
    expect(fields).to include("split" => "1", "period[name]" => "Flash sale", "period[ends_on]" => "2027-02-12")

    post manage_course_price_periods_path(run_id: run.id), params: { split: "1", period: inside }
    expect(run.price_periods.order(:ends_on).pluck(:name)).to eq([ "Early bird", "Flash sale", "Early bird" ])

    patch manage_course_price_period_path(early), params: { period: { name: "Early bird", price_dollars: "239", starts_on: "2027-02-01", ends: "date", ends_on: "2027-02-09" } }
    expect(early.reload.price_cents).to eq(23_900)
    patch manage_course_price_period_path(early), params: { period: { name: "Early bird", price_dollars: "239", ends: "date", ends_on: "2027-02-11" } }
    expect(flash[:alert]).to include("These days overlap Flash sale")

    delete manage_course_price_period_path(early)
    expect(flash[:notice]).to eq("Early bird removed.")
    expect(CoursePricePeriod.exists?(early.id)).to be(false)
  end

  it "keeps a price to its own organization" do
    other = create(:production, organization: create(:organization), production_type: "course")
    theirs = CoursePricePeriod.create!(production: other, price_cents: 100, ends_days_before: 7)
    delete manage_course_price_period_path(theirs)
    expect(response).to have_http_status(:not_found)
    post manage_course_price_periods_path(production_id: other.id), params: { period: { price_dollars: "1", ends: "date", ends_on: "2027-03-01" } }
    expect(response).to have_http_status(:not_found)
    get manage_course_setup_path(other)
    expect(response).to have_http_status(:not_found)
  end

  it "shows a run the course's prices until it has its own, then lets it set them" do
    another_run
    CourseSetup.ensure!(course)
    CoursePricePeriod.create!(production: course, name: "Early bird", price_cents: 24_900, ends_days_before: 14)
    get manage_edit_course_offering_path(run, tab: 3)
    expect(response).to have_http_status(:ok)
    prices = doc.at_css("[data-run-card='prices']")
    expect(prices.text.squish).to include("Override the course's prices for this run")
    expect(prices.at_css("#run_own_prices")["checked"]).to be_nil
    expect(doc.at_css("[data-run-card='spots']").text.squish).to include("Override the course's seats for this run", "Limit the seats in this run")
    expect(doc.at_css("[data-run-card='fees']").text.squish).to include("Override the course's fees for this run")
    periods = doc.at_css("[data-run-card='periods']").text.squish
    expect(periods).to include("These are Improv 101's", "Early bird", "Through Tuesday, March 2", "Change Improv 101's prices")
    expect(periods).not_to include("Add a price for a period")

    # A period of its own needs its own prices first.
    post manage_course_price_periods_path(run_id: run.id), params: { period: { price_dollars: "199", ends: "date", ends_on: "2027-02-20" } }
    expect(flash[:alert]).to eq("Turn on this run's own prices first.")

    patch manage_course_offering_path(run), params: { tab: "3", course_offering: { own_prices: "1", price_dollars: "275", own_capacity: "1", limit_spots: "1", capacity: "8", own_fees: "1", fee_mode: "org" } }
    expect(run.reload.attributes.slice("own_prices", "price_cents", "own_capacity", "capacity", "fee_mode"))
      .to eq("own_prices" => true, "price_cents" => 27_500, "own_capacity" => true, "capacity" => 8, "fee_mode" => "org")
    # Its own prices start with no periods: the course's no longer apply.
    expect(run.current_price_cents).to eq(27_500)

    post manage_course_price_periods_path(run_id: run.id), params: { period: { name: "Friends", price_dollars: "199", ends: "days", ends_days_before: "20" } }
    expect(run.reload.price_periods.sole.attributes.slice("name", "price_cents", "ends_days_before")).to eq("name" => "Friends", "price_cents" => 19_900, "ends_days_before" => 20)
    get manage_edit_course_offering_path(run, tab: 3)
    expect(doc.at_css("[data-run-card='periods']").text.squish).to include("Friends", "Through Wednesday, February 24", "Add a price for a period")

    # Back to the course's: its price and seats return.
    patch manage_course_offering_path(run), params: { tab: "3", course_offering: { own_prices: "0", own_capacity: "0", own_fees: "0" } }
    expect(run.reload.attributes.slice("own_prices", "price_cents", "own_capacity", "capacity", "fee_mode"))
      .to eq("own_prices" => false, "price_cents" => 29_900, "own_capacity" => false, "capacity" => 12, "fee_mode" => nil)
    expect(run.current_price_cents).to eq(24_900)
  end
end
