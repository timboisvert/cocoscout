# frozen_string_literal: true

require "rails_helper"

# The course's prices and spots page, a run's Prices and spots tab, and the
# windows that add, change, and remove a price for a period.
RSpec.describe "Course prices and spots (manage)", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, name: "Stars & Garters", owner: owner) }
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

  it "shows the course's regular price, its periods with what the student pays, its spots, its fees, and its runs" do
    CourseSetup.ensure!(course)
    CoursePricePeriod.create!(production: course, name: "Early bird", price_cents: 24_900, ends_days_before: 14)
    get manage_course_setup_path(course)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Improv 101: prices and spots", "Regular price", "Prices by period", "Limit the spots in each run")
    periods = doc.at_css("[data-settings-card='course-periods']").text.squish
    expect(periods).to include("Early bird", "Through Tuesday, March 2", "$249.00", "The student pays $257.26", "Regular price", "Every other day", "$299.00", "The student pays $308.75",
                               "Add a price for a period")
    expect(doc.at_css("[data-settings-card='course-fees']").text.squish).to include("Override Courses settings' fees for Improv 101", "Students pay the fees")
    expect(doc.at_css("[data-settings-card='course-runs']").text.squish).to include("Starts Tuesday, March 16", "The course's prices", "The course's spots", "$249.00", "Early bird through Mar 2")
    expect(response.body).not_to include("turbo_confirm", "data-turbo-confirm")
  end

  it "opens the course's page and a run's prices tab for an organization that taxes its courses" do
    TicketTaxSetting.save!(org, kind: "courses", name: "Sales tax", percent: "10.25", mode: "added")
    get manage_course_setup_path(course)
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-settings-card='course-price'] [data-controller='fee-calculator']")["data-fee-calculator-tax-bps-value"]).to eq("1025")
    get manage_edit_course_offering_path(run, tab: 3)
    expect(response).to have_http_status(:ok)
  end

  it "saves the course's price, spots, and fees, and every run without its own takes them" do
    patch manage_course_setup_path(course), params: { card: "price", price_dollars: "325" }
    expect(flash[:notice]).to eq("Saved. Every run that uses this course's prices costs $325.00.")
    expect(run.reload.price_cents).to eq(32_500)

    patch manage_course_setup_path(course), params: { card: "spots", limit_spots: "1", capacity: "16" }
    expect(run.reload.capacity).to eq(16)
    patch manage_course_setup_path(course), params: { card: "spots", limit_spots: "0" }
    expect(run.reload.capacity).to be_nil
    patch manage_course_setup_path(course), params: { card: "spots", limit_spots: "1", capacity: "" }
    expect(flash[:alert]).to eq("Enter how many spots each run has.")

    patch manage_course_setup_path(course), params: { card: "fees", own_fees: "1", fee_mode: "org" }
    expect(run.reload.effective_fee_mode).to eq("org")
    patch manage_course_setup_path(course), params: { card: "fees", own_fees: "0" }
    expect(run.reload.effective_fee_mode).to eq("buyer")
  end

  it "adds a period, asks before splitting another, changes one, and removes one" do
    post manage_course_price_periods_path(production_id: course.id),
         params: { period: { name: "Early bird", price_dollars: "249", starts_on: "2027-02-01", ends: "date", ends_on: "2027-03-02" } }
    expect(flash[:notice]).to eq("Early bird saved.")
    early = CoursePricePeriod.of_course(course.id).sole

    inside = { name: "Flash sale", price_dollars: "199", starts_on: "2027-02-10", ends: "date", ends_on: "2027-02-12" }
    post manage_course_price_periods_path(production_id: course.id), params: { period: inside }
    expect(CoursePricePeriod.count).to eq(1)
    follow_redirect!
    confirm = doc.at_css("[data-split-confirm]")
    expect(confirm.text.squish).to include("Early bird covers these days. Adding this price splits it in two", "Split it and add this price", "Cancel")
    fields = confirm.css("input[type=hidden]").to_h { |input| [ input["name"], input["value"] ] }
    expect(fields).to include("split" => "1", "period[name]" => "Flash sale", "period[ends_on]" => "2027-02-12")

    post manage_course_price_periods_path(production_id: course.id), params: { split: "1", period: inside }
    expect(CoursePricePeriod.of_course(course.id).order(:ends_on).pluck(:name)).to eq([ "Early bird", "Flash sale", "Early bird" ])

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
    theirs = CoursePricePeriod.create!(production: other, price_cents: 100, ends_on: Date.new(2027, 3, 1))
    delete manage_course_price_period_path(theirs)
    expect(response).to have_http_status(:not_found)
    post manage_course_price_periods_path(production_id: other.id), params: { period: { price_dollars: "1", ends: "date", ends_on: "2027-03-01" } }
    expect(response).to have_http_status(:not_found)
    get manage_course_setup_path(other)
    expect(response).to have_http_status(:not_found)
  end

  it "shows a run the course's prices until it has its own, then lets it set them" do
    CourseSetup.ensure!(course)
    CoursePricePeriod.create!(production: course, name: "Early bird", price_cents: 24_900, ends_days_before: 14)
    get manage_edit_course_offering_path(run, tab: 3)
    expect(response).to have_http_status(:ok)
    prices = doc.at_css("[data-run-card='prices']")
    expect(prices.text.squish).to include("Override the course's prices for this run")
    expect(prices.at_css("#run_own_prices")["checked"]).to be_nil
    expect(doc.at_css("[data-run-card='spots']").text.squish).to include("Override the course's spots for this run", "Limit the spots in this run")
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

    # Back to the course's: its price and spots return.
    patch manage_course_offering_path(run), params: { tab: "3", course_offering: { own_prices: "0", own_capacity: "0", own_fees: "0" } }
    expect(run.reload.attributes.slice("own_prices", "price_cents", "own_capacity", "capacity", "fee_mode"))
      .to eq("own_prices" => false, "price_cents" => 29_900, "own_capacity" => false, "capacity" => 12, "fee_mode" => nil)
    expect(run.current_price_cents).to eq(24_900)
  end
end
