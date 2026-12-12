# frozen_string_literal: true

require "rails_helper"

# Courses' own sales reports: by date, by course, and inside a course by
# run and by named price (CourseSalesReport, Manage::CourseReportsController).
RSpec.describe "Course sales reports (manage)", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, name: "Stars & Garters", owner: owner, time_zone: "Central Time (US & Canada)") }
  let(:improv) { create(:production, organization: org, name: "Improv 101", production_type: "course") }
  let(:magic) { create(:production, organization: org, name: "Card Magic", production_type: "course") }
  let(:spring) { create(:course_offering, production: improv, title: "Improv 101", price_cents: 29_900, created_at: Time.zone.local(2027, 1, 5)) }
  let(:fall) { create(:course_offering, production: improv, title: "Improv 101", price_cents: 29_900, created_at: Time.zone.local(2027, 2, 1)) }
  let(:cards) { create(:course_offering, production: magic, title: "Card Magic", price_cents: 10_000) }

  def register(offering, at:, cents: offering.price_cents, tax: 0, fee: 0, name: nil, status: "confirmed", channel: "online", refunded: nil)
    create(:course_registration, course_offering: offering, person: create(:person), status: status, amount_cents: cents, tax_cents: tax,
                                 cocoscout_fee_cents: fee, price_name: name, channel: channel, paid_at: at, registered_at: at, refunded_cents: refunded)
  end

  before do
    travel_to Time.zone.local(2027, 3, 20, 12, 0)
    create(:show, production: improv, course_offering: spring, event_type: "class", date_and_time: Time.zone.local(2027, 4, 6, 19, 0))
    central = Time.find_zone("Central Time (US & Canada)")
    register(spring, at: central.local(2027, 3, 1, 10), cents: 24_900, tax: 2_552, name: "Early bird")
    register(spring, at: central.local(2027, 3, 1, 23, 30), cents: 24_900, tax: 2_552, fee: 847, name: "Early bird")
    register(spring, at: central.local(2027, 3, 9, 9), tax: 3_065)
    register(spring, at: central.local(2027, 3, 9, 15), tax: 3_065, status: "refunded", refunded: 32_965)
    register(spring, at: central.local(2027, 3, 10, 9), cents: 0, channel: "manual")
    register(fall, at: central.local(2027, 2, 14, 9), tax: 3_065)
    register(cards, at: central.local(2027, 3, 15, 9))
    create(:organization_role, :manager, user: owner, organization: org)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  def doc = Nokogiri::HTML(response.body)
  def table_rows = doc.css("[data-report-table] tbody tr").map { |tr| tr.css("td").map { |td| td.text.squish } }
  def total_row = doc.css("[data-report-table] tfoot td").map { |td| td.text.squish }

  it "adds a period up by day, week, or month, by the organization's own calendar, with a chart and tax in its own column" do
    get manage_course_sales_by_date_path
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Course Sales by Date", "before tax and fees", "Tax has its own column")
    expect(doc.css("[data-report-table] thead th").map { |th| th.text.squish }).to eq([ "Day", "Registrations", "Course sales", "Tax", "Fees", "Refunded", "You keep" ])
    # 11:30 PM Central on March 1 is March 1, though it is March 2 in UTC.
    expect(table_rows).to eq([
      [ "Monday, March 1", "2", "$498.00", "$51.04", "$8.47", "$0.00", "$489.53" ],
      [ "Tuesday, March 9", "1", "$299.00", "$30.65", "$0.00", "$329.65", "$299.00" ],
      [ "Wednesday, March 10", "1", "$0.00", "$0.00", "$0.00", "$0.00", "$0.00" ],
      [ "Monday, March 15", "1", "$100.00", "$0.00", "$0.00", "$0.00", "$100.00" ]
    ])
    expect(total_row).to eq([ "March 2027", "5", "$897.00", "$81.69", "$8.47", "$329.65", "$888.53" ])
    switches = doc.at_css("[data-report-switches]")
    expect(switches.css("#report-period option").map(&:text).first(3)).to eq([ "March 2027", "Last 12 months", "All time" ])
    expect(switches.text.squish).to include("Add up", "By day", "Course", "Every course", "Registrations", "Course sales")
    expect(JSON.parse(switches.at_css("[data-controller='line-chart']")["data-line-chart-data-value"])).to include("2027-03-01" => 2, "2027-03-02" => 0, "2027-03-09" => 1)

    get manage_course_sales_by_date_path(grain: "week", production_id: improv.id)
    expect(table_rows.map { |row| row.first(3) }).to eq([ [ "March 1 to 6", "2", "$498.00" ], [ "March 7 to 13", "2", "$299.00" ] ])

    get manage_course_sales_by_date_path(grain: "month", period: "last-12-months")
    expect(table_rows.map { |row| row.first(3) }).to eq([ [ "February 2027", "1", "$299.00" ], [ "March 2027", "5", "$897.00" ] ])

    get manage_course_sales_by_date_path(period: "2027-01")
    expect(response.body).to include("No one registered in this period.")
  end

  it "lists each course, then one course by run and by the price each person registered at" do
    get manage_course_sales_by_course_path
    expect(response.body).to include("Course Sales by Course")
    expect(doc.at_css("#report-period option[selected]").text).to eq("All time")
    expect(table_rows).to eq([
      [ "Improv 101", "5", "$1,096.00", "$112.34", "$8.47", "$329.65", "$1,087.53" ],
      [ "Card Magic", "1", "$100.00", "$0.00", "$0.00", "$0.00", "$100.00" ]
    ])
    expect(total_row.first(3)).to eq([ "All time", "6", "$1,196.00" ])
    expect(doc.at_css("[data-report-table] tbody a")["href"]).to eq(manage_course_sales_course_path(improv, period: "all"))

    get manage_course_sales_course_path(improv)
    expect(response.body).to include("Improv 101: sales")
    expect(doc.css("[data-report-table] thead th").first.text).to eq("Run")
    expect(table_rows.map { |row| row.first(3) }).to eq([ [ "Improv 101", "1", "$299.00" ], [ "Improv 101, starting April 6, 2027", "4", "$797.00" ] ])

    get manage_course_sales_course_path(improv, view: "price")
    expect(doc.css("[data-report-table] thead th").first.text).to eq("Price")
    expect(table_rows.map { |row| row.first(3) }).to eq([ [ "Early bird", "2", "$498.00" ], [ "Regular price", "2", "$598.00" ], [ "Added by hand", "1", "$0.00" ] ])
    expect(table_rows.second.last(2)).to eq([ "$329.65", "$598.00" ])
  end

  it "downloads each report as a spreadsheet with the same columns, and keeps a course to its own organization" do
    get manage_course_sales_by_course_path(format: :csv)
    expect(response.media_type).to eq("text/csv")
    lines = CSV.parse(response.body)
    expect(lines.first).to eq([ "Course", "Registrations", "Course sales", "Tax", "Fees", "Refunded", "You keep" ])
    expect(lines.second.first(3)).to eq([ "Improv 101", "5", "1096.0" ])

    get manage_course_sales_course_path(improv, view: "price", format: :csv)
    expect(CSV.parse(response.body).second.first(2)).to eq([ "Early bird", "2" ])

    other = create(:production, organization: create(:organization), production_type: "course")
    get manage_course_sales_course_path(other)
    expect(response).to have_http_status(:not_found)
  end

  it "is closed to someone who can only view the organization's productions" do
    viewer = create(:user, password: password)
    create(:organization_role, user: viewer, organization: org, company_role: "viewer")
    get signout_path
    post handle_signin_path, params: { email_address: viewer.email_address, password: password }
    post set_organization_path(id: org.id)
    [ manage_course_sales_by_date_path, manage_course_sales_by_course_path, manage_course_sales_course_path(improv) ].each do |path|
      get path
      expect(response).to redirect_to(manage_path)
      expect(flash[:notice]).to eq("That report isn't open to you. One of your organization's managers can give you access.")
    end
    # So Courses doesn't offer them.
    get manage_course_offerings_path
    expect(response.body).not_to include(manage_course_sales_by_date_path)
  end

  it "is offered from Courses, and from Reports in its Courses section in place of Course Revenue & Fees" do
    get manage_course_offerings_path
    expect(response.body).to include("Reports", manage_course_sales_by_date_path)
    courses = ReportCatalog::SECTIONS.find { |section| section[:key] == :courses }
    expect(courses[:reports].map { |report| report[:title] }).to eq([ "Course Sales by Date", "Course Sales by Course" ])
    expect(ReportCatalog::REPORTS.values.map { |report| report[:title] }).not_to include("Course Revenue & Fees")

    # Each course report switches to the other.
    get manage_course_sales_by_date_path
    labels = doc.css("[data-report-switches] [data-dropdown-filter-label]").map { |label| label.text.strip }
    expect(labels.first).to eq("Course Sales by Date")
    expect(response.body).to include(manage_course_sales_by_course_path(period: "2027-03"))
  end
end
