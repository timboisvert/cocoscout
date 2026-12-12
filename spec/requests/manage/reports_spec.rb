# frozen_string_literal: true

require "rails_helper"

# Reports is made of each section's own reports (ReportCatalog; Tim,
# 2026-12-12: "only show the sections a person is using, has need of, and
# have access to ... We want the report section to feel like it belongs to
# the pieces it's made of").
RSpec.describe "Manage::Reports", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  # Without books, as an organization starts (the factory sets them up).
  let!(:org) { create(:organization, :pro, owner: owner, books_categories_set_up_at: nil) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, name: "Rising Stars") }

  def sign_in(user)
    get signout_path
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    post set_organization_path(id: org.id)
  end

  def page = Nokogiri::HTML(response.body)

  # The sections listed on Reports, each with its reports.
  def listed
    page.css("[data-report-section]").to_h { |section| [ section["data-report-section"], section.css("[data-report]").map { |r| r["data-report"] } ] }
  end

  def role(*roles)
    user = create(:user, password: password)
    create(:organization_role, user: user, organization: org, company_role: "viewer").apply_access!(roles: roles)
    user
  end

  before { sign_in(owner) }

  describe "the sections" do
    it "says there is nothing to report on until the organization uses something" do
      get manage_reports_path
      expect(response).to have_http_status(:ok)
      expect(listed).to eq({})
      expect(response.body).to include("Nothing to report on yet")
    end

    it "lists a section once the organization uses what its reports read, each named and drawn as the side list does" do
      show = create(:show, production: production, date_and_time: 3.days.ago)
      get manage_reports_path
      expect(listed).to eq("shows" => [ "events_summary" ])
      expect(page.at_css("[data-report-section='shows'] h2").text.squish).to eq("Shows & Events")

      # A show's money worked out: Money's revenue reports, not Payouts
      # Summary until a payout is worked out.
      create(:show_financials, show: show)
      get manage_reports_path
      expect(listed["money"]).to eq(%w[revenue_by_production revenue_over_time])
      create(:show_payout, show: show)
      get manage_reports_path
      expect(listed["money"]).to eq(%w[revenue_by_production revenue_over_time payouts_summary])

      # Somebody cast.
      create(:show_person_role_assignment, show: show)
      get manage_reports_path
      expect(listed.keys).to eq(%w[money shows casting])

      # Courses of its own.
      create(:production, organization: org, production_type: "course")
      get manage_reports_path
      expect(listed["courses"]).to eq(%w[course_sales_by_date course_sales_by_course])
      expect(listed.keys).not_to include("ticketing", "contracts")
    end

    it "opens for a Pro organization that writes contracts or runs courses, though it sells no tickets and keeps no money" do
      other = create(:user, password: password)
      contracts_org = create(:organization, :pro, owner: other, started_sections: [], books_categories_set_up_at: nil)
      create(:organization_role, :manager, user: other, organization: contracts_org)
      create(:production, organization: contracts_org, production_type: "course")
      get signout_path
      post handle_signin_path, params: { email_address: other.email_address, password: password }
      post set_organization_path(id: contracts_org.id)

      get manage_reports_path
      expect(response.body).not_to include("data-open-section=")
      expect(listed).to eq("courses" => %w[course_sales_by_date course_sales_by_course])
    end
  end

  it "renders each built report, every one with the same bar of switches, and downloads each as a spreadsheet" do
    [
      manage_report_revenue_by_production_path,
      manage_report_revenue_over_time_path,
      manage_report_events_summary_path,
      manage_report_cast_participation_path,
      manage_report_payouts_summary_path,
      manage_report_ticket_sales_by_show_path,
      manage_report_ticket_sales_by_type_path,
      manage_report_ticket_sales_by_channel_path,
      manage_report_ticket_buyers_path,
      manage_report_contract_payments_path,
      manage_course_sales_by_date_path,
      manage_course_sales_by_course_path
    ].each do |path|
      get path
      expect(response).to have_http_status(:ok), "expected #{path} to render"
      expect(page.css("[data-report-switches] select#report-period").size).to eq(1), "expected #{path} to have the Period select"
      expect(page.css(".report-printable form select")).to be_empty, "expected #{path} to have no form selects"

      get "#{path}.csv"
      expect(response).to have_http_status(:ok), "expected #{path} to download"
      expect(response.media_type).to eq("text/csv"), "expected #{path} to be CSV"
      expect(response.headers["Content-Disposition"]).to include(".csv")
    end
  end

  it "counts the period's shows, by the day of each show, and calls revenue over time Show Revenue by Date" do
    travel_to(Time.zone.local(2026, 11, 17, 12)) do
      create(:show_financials, show: create(:show, production: production, date_and_time: Time.zone.local(2026, 11, 7, 20)), ticket_count: 40, ticket_revenue: 600)
      create(:show_financials, show: create(:show, production: production, date_and_time: Time.zone.local(2026, 9, 12, 20)), ticket_count: 10, ticket_revenue: 150)

      get manage_report_revenue_by_production_path
      expect(page.at_css("#report-period option[selected]").text).to eq("All time")
      expect(page.css("[data-report-table] tbody tr td").map { |td| td.text.strip }).to eq([ "Rising Stars", "2", "50", "$750.00" ])

      get manage_report_revenue_by_production_path(period: "2026-11")
      expect(page.css("[data-report-table] tfoot td").map { |td| td.text.strip }).to eq([ "November 2026", "1", "40", "$600.00" ])

      get manage_report_revenue_over_time_path
      expect(page.text.squish).to include("Show Revenue by Date", "Your books' profit and loss is in Books.")
      expect(page.at_css("#report-period option[selected]").text).to eq("Last 12 months")
      # Twelve months, not thirteen; a row for each month with revenue.
      expect(JSON.parse(page.at_css("[data-controller='line-chart']")["data-line-chart-data-value"]).size).to eq(12)
      expect(page.css("[data-report-table] tbody tr").map { |tr| tr.at_css("td").text.strip }).to eq([ "September 2026", "November 2026" ])

      get manage_report_revenue_over_time_path(grain: "week", period: "2026-11")
      expect(page.css("[data-report-table] tbody tr td").first.text.strip).to eq("November 1 to 7")
    end
  end

  describe "Books' statements" do
    before { create(:show_financials, show: create(:show, production: production, date_and_time: 3.days.ago)) }

    it "are listed under Money once the organization keeps books, and open in Books, never as a copy" do
      get manage_reports_path
      expect(listed["money"]).to eq(%w[revenue_by_production revenue_over_time])

      org.update!(books_categories_set_up_at: Time.current)
      get manage_reports_path
      expect(listed["money"]).to eq(%w[books_profit_and_loss books_balance_sheet books_cash_flow books_year_summary revenue_by_production revenue_over_time])
      money = page.at_css("[data-report-section='money']")
      expect(money.css("a").map { |a| a["href"] }.first(4))
        .to eq([ manage_money_statements_path(kind: "pnl"), manage_money_statements_path(kind: "balance"), manage_money_statements_path(kind: "cash"), manage_money_tax_year_path ])
      expect(money.text.squish).to include("Profit and Loss", "From your books", "Show Revenue by Production")

      get manage_money_statements_path(kind: "balance")
      expect(response).to have_http_status(:ok)
      # Not a report page here, so not in the revenue reports' Report switch.
      get manage_report_revenue_by_production_path
      expect(page.css("[data-report-switches] a").map(&:text).map(&:squish)).not_to include("Profit and Loss")
    end

    it "are for whoever reads Books: an Accountant, not a Show scheduler who reads show money" do
      org.update!(books_categories_set_up_at: Time.current)
      sign_in(role("accountant"))
      get manage_reports_path
      expect(listed["money"]).to include("books_profit_and_loss", "books_year_summary")

      sign_in(role("show_scheduler"))
      get manage_reports_path
      expect(listed["money"]).to eq(%w[revenue_by_production revenue_over_time])
    end
  end

  describe "ticketing reports" do
    # Mid-month, so the show five days out lands in this month's report (it
    # fell into next month, and off the page, in a month's last five days).
    around { |example| travel_to(Time.zone.now.change(day: 10, hour: 12)) { example.run } }

    before do
      TicketingProfile.for(org).update!(enabled: true)
      listing = create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 19, min: 30)))
      tier = listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60)
      order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "2" })
      order.update!(buyer_name: "Dana Scully", buyer_email: "dana@example.com")
      TicketOrderSettlement.settle!(order, payment_intent_id: "pi_1", charge_id: "ch_1")
    end

    it "live in the Reports section for the organization's managers, and switch from one to another" do
      get manage_reports_path
      expect(listed["ticketing"]).to eq(%w[ticket_sales_by_show ticket_sales_by_date ticket_sales_by_type ticket_sales_by_channel ticket_buyers ticket_taxes])
      expect(response.body).to include("Ticket Sales by Show", "Ticket Buyers", "Sales Tax", manage_ticket_taxes_path)

      get manage_report_ticket_sales_by_show_path
      expect(response.body).to include("Ticket Sales by Show", "Count each sale by", "Held for the show", "$40.00", "Download spreadsheet")
      # The Report switch: the section's other report pages, never Sales tax.
      report_switch = page.at_css("[data-report-switches] [data-controller='dropdown']")
      expect(report_switch.css("a").map(&:text).map(&:squish))
        .to eq([ "Ticket Sales by Show", "Ticket Sales by Date", "Ticket Sales by Type", "Ticket Sales by Channel", "Ticket Buyers" ])
      expect(report_switch.css("a").map { |a| a["href"] }).to include(manage_report_ticket_buyers_path(period: Date.current.strftime("%Y-%m")))

      get manage_report_ticket_sales_by_type_path(basis: "event")
      expect(response.body).to include("General")
      expect(page.css("[data-report-switches] [data-dropdown-filter-label]").map { |label| label.text.strip }).to include("The day of the show")
      get manage_report_ticket_sales_by_channel_path
      expect(response.body).to include("Online")
      get manage_report_ticket_buyers_path
      expect(response.body).to include("Dana Scully", "dana@example.com")

      get manage_report_ticket_sales_by_show_path(format: :csv, basis: "event")
      expect(response.media_type).to eq("text/csv")
      expect(response.body).to include("Show,Sold here,Other sites,Comps")

      # The Ticketing home points at its section of Reports.
      get manage_ticketing_path
      expect(response.body).to include(manage_reports_path(anchor: "ticketing"))
    end

    describe "for the roles on the team" do
      # Ticket sales fill in the show's financials (TicketSalesSync), so
      # Money's revenue reports are in use too.
      before { create(:production, organization: org, production_type: "course") }

      it "give a Box office role Ticketing's reports, buyers and Sales tax too, and nothing else" do
        sign_in(role("box_office"))
        get manage_reports_path
        expect(response).to have_http_status(:ok)
        expect(listed.keys).to eq(%w[ticketing])
        expect(listed["ticketing"]).to include("ticket_buyers", "ticket_taxes")
        # Reports is in the side list for them.
        expect(page.css("a[href='#{manage_reports_path}']")).to be_present

        get manage_report_ticket_sales_by_date_path
        expect(response).to have_http_status(:ok)
        get manage_report_ticket_buyers_path
        expect(response.body).to include("dana@example.com")

        [ manage_report_revenue_by_production_path, manage_course_sales_by_date_path, manage_report_contract_payments_path ].each do |path|
          get path
          expect(response).to redirect_to(manage_reports_path), "expected #{path} to be refused"
          expect(flash[:notice]).to eq("That report isn't open to you. One of your organization's managers can give you access.")
        end
      end

      it "give the Reports grant every section's reports but the buyers' contact details and the Sales tax page, with Download spreadsheet" do
        sign_in(role("accountant"))
        get manage_reports_path
        expect(listed.keys).to eq(%w[ticketing courses money shows])
        expect(listed["ticketing"]).to eq(%w[ticket_sales_by_show ticket_sales_by_date ticket_sales_by_type ticket_sales_by_channel])
        expect(response.body).not_to include(manage_ticket_taxes_path)

        get manage_report_ticket_sales_by_show_path
        expect(response).to have_http_status(:ok)
        expect(response.body).to include("Download spreadsheet")
        # Course sales, though Courses itself isn't theirs; back to Reports.
        get manage_course_sales_by_course_path
        expect(response).to have_http_status(:ok)
        expect(page.at_css("a[title='Back to Reports']")).to be_present

        get manage_report_ticket_buyers_path
        expect(response).to redirect_to(manage_reports_path)
      end

      it "keep Reports from a role that reads no section's reports" do
        user = role("marketing")
        sign_in(user)
        get manage_reports_path
        expect(response).to redirect_to(manage_path)
        get manage_path
        expect(page.css("a[href='#{manage_reports_path}']")).to be_empty
        get manage_report_events_summary_path
        expect(response).to redirect_to(manage_path)
      end
    end
  end

  it "gates reports behind the Pro plan" do
    free_owner = create(:user, password: password)
    free_org = create(:organization, owner: free_owner)
    create(:organization_role, :manager, user: free_owner, organization: free_org)
    get signout_path
    post handle_signin_path, params: { email_address: free_owner.email_address, password: password }
    post set_organization_path(id: free_org.id)

    get manage_reports_path
    expect(response).to be_an_open_section_page
    expect(response.body).to include("Reports")
  end
end
