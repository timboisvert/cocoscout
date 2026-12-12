# frozen_string_literal: true

require "rails_helper"

# Reports → Ticket Sales by Date: a row per day, week, or month with the
# money, the shared line chart, and the one bar of switches every report
# has: the Report switch, the pink Period select, and pink dropdowns for the
# day a sale counts on, how the rows add up, and the production.
RSpec.describe "Ticket Sales by Date", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:production) { create(:production, organization: org, name: "Rising Stars") }
  let!(:other) { create(:production, organization: org, name: "Late Show") }

  after { travel_back }

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    TicketingProfile.for(org).update!(enabled: true)
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    travel_to(Time.zone.local(2026, 11, 17, 12))
    listing = create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: Time.zone.local(2026, 11, 27, 19, 30)))
    tier = listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60)
    travel_to(Time.zone.local(2026, 11, 18, 12))
    order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "2" })
    order.update!(buyer_name: "Dana Scully", buyer_email: "dana@example.com")
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_1", charge_id: "ch_1")
    travel_to(Time.zone.local(2026, 11, 20, 12))
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  it "is listed in Reports and on Ticketing's home, and shows a row per day with the chart" do
    get manage_reports_path
    expect(response.body).to include("Ticket Sales by Date", manage_report_ticket_sales_by_date_path)
    get manage_ticketing_path
    expect(response.body).to include("Ticket sales by date", manage_report_ticket_sales_by_date_path)

    get manage_report_ticket_sales_by_date_path
    expect(response).to have_http_status(:ok)
    page = Nokogiri::HTML(response.body)
    expect(page.css("[data-report-table] thead th").map(&:text))
      .to eq([ "Day", "Orders", "Tickets sold", "Comps", "Ticket sales", "Products", "Tax", "Fees", "Refunded", "You keep" ])
    row = page.css("[data-report-table] tbody tr").sole.css("td").map { |cell| cell.text.strip }
    expect(row.first(7)).to eq([ "Wednesday, November 18", "1", "2", "0", "$40.00", "$0.00", "$4.10" ])
    expect(page.css("[data-report-table] tfoot td").first.text).to eq("November 2026")

    # The shared chart, twice (tickets and money), with every day of the month.
    charts = page.css("[data-report-switches] [data-controller='line-chart']")
    expect(charts.size).to eq(2)
    tickets = JSON.parse(charts.first["data-line-chart-data-value"])
    expect(tickets.size).to eq(30)
    expect(tickets["2026-11-18"]).to eq(2)
    expect(JSON.parse(charts.last["data-line-chart-data-value"])["2026-11-18"]).to eq(40.0)
    expect(charts.last["data-line-chart-format-value"]).to eq("money")

    # The pink Period select and the pink dropdowns; never a form select for a switch.
    period = page.at_css("[data-report-switches] select#report-period")
    expect(period["data-action"]).to eq("change->page-frame#choose")
    expect(period["class"]).to include("bg-pink-500")
    expect(period.css("option").map(&:text)).to include("November 2026", "Last 12 months", "Q4 2026")
    expect(page.css("[data-report-switches] select").size).to eq(1)
    expect(page.css("[data-report-switches] [data-dropdown-filter-label]").map { |label| label.text.strip })
      .to eq([ "Ticket Sales by Date", "The day it sold", "By day", "Every production" ])
  end

  it "adds up by week or month, counts by the day of the show, narrows to a production, and downloads" do
    get manage_report_ticket_sales_by_date_path(grain: "week")
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-report-table] thead th").text).to eq("Week")
    expect(page.css("[data-report-table] tbody tr td").first.text.strip).to eq("November 15 to 21")
    # Every other choice is kept on each link.
    expect(response.body).to include("basis=event&amp;grain=week")

    get manage_report_ticket_sales_by_date_path(grain: "month", period: "last-12-months", basis: "event")
    page = Nokogiri::HTML(response.body)
    expect(page.css("[data-report-table] tbody tr td").first.text.strip).to eq("November 2026")
    expect(page.css("[data-report-table] tfoot td").first.text).to eq("Last 12 months")
    expect(JSON.parse(page.at_css("[data-controller='line-chart']")["data-line-chart-data-value"]).size).to eq(12)

    get manage_report_ticket_sales_by_date_path(basis: "event")
    expect(Nokogiri::HTML(response.body).css("[data-report-table] tbody tr td").first.text.strip).to eq("Friday, November 27")

    get manage_report_ticket_sales_by_date_path(production_id: other.id)
    expect(response.body).to include("No tickets were sold in this period.", "No data for this report yet")
    expect(Nokogiri::HTML(response.body).css("[data-dropdown-filter-label]").last.text.strip).to eq("Late Show")

    # Another organization's production is not a choice.
    elsewhere = create(:production, organization: create(:organization, :pro))
    get manage_report_ticket_sales_by_date_path(production_id: elsewhere.id)
    expect(Nokogiri::HTML(response.body).css("[data-report-table] tbody tr td").first.text.strip).to eq("Wednesday, November 18")

    get manage_report_ticket_sales_by_date_path(format: :csv, grain: "week")
    expect(response.media_type).to eq("text/csv")
    expect(response.body).to include("Week,Orders,Tickets sold,Comps,Ticket sales,Products,Tax,Fees,Refunded,You keep", "November 15 to 21,1,2,0,40.0,0.0,4.1")
  end
end
