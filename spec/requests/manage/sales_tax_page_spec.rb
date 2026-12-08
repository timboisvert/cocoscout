# frozen_string_literal: true

require "rails_helper"

# The Sales tax page (Tim, 2026-10-12, and under Money → Taxes since
# 2026-11-28): what's collected, what's set aside, where each tax is paid,
# each return's walk-through, and marking it paid; plus the setting that
# keeps the tax set aside.
RSpec.describe "Sales tax page", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner, stripe_account_id: "acct_sg", payouts_enabled: true) }
  let(:listing) do
    create(:ticket_listing, organization: org,
                            show: create(:show, production: create(:production, organization: org), date_and_time: Time.zone.local(2026, 10, 10, 19, 30)))
  end
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }

  before do
    create(:organization_role, :manager, user: owner, organization: org)
    TicketingProfile.for(org).update!(enabled: true)
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    org.update_column(:sales_tax_set_aside_since, Date.new(2026, 10, 1))
    travel_to(Time.zone.local(2026, 10, 1, 12)) do
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
      order.update!(buyer_name: "Dana Scully", buyer_email: "dana@example.com")
      TicketOrderSettlement.settle!(order, payment_intent_id: "pi_sale")
    end
    travel_to(Time.zone.local(2026, 10, 13, 12))
    TicketMoneyReleaseJob.perform_now
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
  end

  after { travel_back }

  it "shows what's set aside, marks the month paid, and undoes it, for a tax with nothing entered about where it is paid" do
    get manage_ticket_taxes_path(period: "2026-10")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Set aside today", "$4.10", "2026, month by month", "Sales tax 10.25%", "Mark paid",
                                     "Enter where it is paid", "CocoScout doesn't know who this tax is paid to or when")
    expect(response.body).not_to include("Chicago")
    get manage_ticket_balance_path
    expect(response.body).to include("Set aside for sales tax: <span class=\"tabular-nums\">$4.10</span>")

    post manage_ticket_tax_remittances_path,
         params: { remittance: { tax_name: "Sales tax", rate_bps: 1025, basis: "sale", period_start: "2026-10-01", period_end: "2026-10-31",
                                 amount: "4.10", paid_on: "2026-10-13", reference: "CHI-123" } }
    expect(response).to redirect_to(manage_ticket_taxes_path)
    expect(flash[:notice]).to include("Sales tax for October 2026 marked paid")
    remittance = org.sales_tax_remittances.sole
    expect(remittance).to have_attributes(amount_cents: 410, reference: "CHI-123", recorded_by_id: owner.id)
    expect(SalesTaxSetAside.cents(org)).to eq(0)

    get manage_ticket_taxes_path
    expect(response.body).to include("Paid Oct 13", "CHI-123", "Undo marking it paid?", "Returns you have filed", "Paid October 13, 2026")

    delete manage_ticket_tax_remittance_path(remittance)
    expect(org.sales_tax_remittances).to be_empty
    expect(SalesTaxSetAside.cents(org)).to eq(410)
  end

  it "won't mark a tax paid that isn't one of the organization's" do
    post manage_ticket_tax_remittances_path,
         params: { remittance: { tax_name: "Somebody else's tax", rate_bps: 900, basis: "sale", period_start: "2026-10-01", period_end: "2026-10-31", amount: "4.10" } }
    expect(flash[:alert]).to eq("That isn't one of your taxes.")
    expect(org.sales_tax_remittances).to be_empty
  end

  it "shows the tax owed on tickets other sites sold, by source, in the month's rows" do
    tailor = org.ticket_sources.create!(name: "Ticket Tailor", tax_handling: "we_owe")
    financials = ShowFinancials.find_or_create_by!(show: listing.show) { |f| f.revenue_type = "ticket_sales" }
    financials.update!(revenue_type: "ticket_sales")
    financials.ticket_sales_lines.create!(ticket_source: tailor, tickets_sold: 10, amount: 220.50)

    get manage_ticket_taxes_path(period: "2026-10")
    expect(response).to have_http_status(:ok)
    # What arrived had the tax inside it: $200.00 of sales, $20.50 of tax.
    expect(response.body).to include("Tickets Ticket Tailor sold", "1 show", "$200.00", "$20.50", "not set aside here", "In your bank")
    expect(response.body).to include(manage_money_settings_section_path(section: "ticket_sources"))

    # A source that pays its own tax has nothing here.
    tailor.update!(tax_handling: "they_pay")
    get manage_ticket_taxes_path(period: "2026-10")
    expect(response.body).not_to include("Tickets Ticket Tailor sold")
  end

  it "says nothing about any one place's taxes" do
    create(:location, organization: org, city: "Chicago", state: "IL")

    get manage_ticket_taxes_path
    expect(response.body).not_to include("Chicago", "Amusement Tax", "Cook County")
    expect(response.body).to include("CocoScout doesn't decide which taxes apply to you")
  end

  it "takes where a tax is paid once, lists the return with its due date, and walks through filing and paying it" do
    post manage_ticket_tax_schedules_path,
         params: { schedule: { tax_name: "Sales tax", agency_name: "State Department of Revenue", filing_url: "https://tax.example.gov/file",
                               account_number: "ST-4417", frequency: "monthly", due_day: "20", basis: "sale", remind: "1", reminder_days_before: "7" } }
    expect(response).to redirect_to(manage_ticket_taxes_path)
    expect(flash[:notice]).to eq("Saved where Sales tax is paid.")
    expect(org.sales_tax_schedules.sole).to have_attributes(tax_name: "Sales tax", agency_name: "State Department of Revenue", frequency: "monthly",
                                                            due_day: 20, basis: "sale", reminder_days_before: 7, includes_register: false)

    # October isn't over: its return is listed, not open.
    get manage_ticket_taxes_path
    expect(response.body).to include("Sales tax, October 2026", "Opens November 1", "Paid to State Department of Revenue",
                                     "A notification goes to your managers on November 13", "Every month", "The 20th of the next month",
                                     "A notification 7 days before, and on the due day", "ST-4417")
    expect(response.body).not_to include("Enter where it is paid", manage_ticket_tax_return_path(period: "2026-10", tax: "Sales tax"))

    travel_to(Time.zone.local(2026, 11, 12, 12))
    get manage_ticket_taxes_path
    expect(response.body).to include("Due in 8 days", "File and pay", manage_ticket_tax_return_path(period: "2026-10", tax: "Sales tax").gsub("&", "&amp;"),
                                     "October 2026, $4.10, due November 20")

    get manage_ticket_tax_return_path(period: "2026-10", tax: "Sales tax")
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("October 2026 return", "1. Check the numbers", "2. File the return with State Department of Revenue",
                                     "Gross receipts", "$40.00", "Tax collected", "$4.10", "10.25%", "https://tax.example.gov/file", "ST-4417",
                                     "3. Pay $4.10", "4. Record it here", "$4.10 of it is set aside in your CocoScout balance", "Due Friday, November 20")

    post manage_ticket_tax_return_path(period: "2026-10", tax: "Sales tax"), params: { payment: { amount: "4.10", paid_on: "2026-11-12", reference: "CONF-9" } }
    expect(response).to redirect_to(manage_ticket_tax_return_path(period: "2026-10", tax: "Sales tax"))
    expect(org.sales_tax_remittances.sole).to have_attributes(tax_name: "Sales tax", rate_bps: 1025, basis: "sale", amount_cents: 410, reference: "CONF-9",
                                                              period_start: Date.new(2026, 10, 1), period_end: Date.new(2026, 10, 31),
                                                              paid_on: Date.new(2026, 11, 12), recorded_by_id: owner.id)
    expect(SalesTaxSetAside.cents(org)).to eq(0)
    follow_redirect!
    # The money that was set aside is free: a button to the balance page says how much.
    expect(response.body).to include("Marked paid on November 12, 2026", "confirmation CONF-9", "Withdraw $4.10 from your balance", manage_ticket_balance_path)

    get manage_ticket_taxes_path
    expect(response.body).to include("Nothing is waiting to be filed", "Paid Nov 12", "See the return")

    # Paying it twice isn't possible; undoing it puts everything back.
    post manage_ticket_tax_return_path(period: "2026-10", tax: "Sales tax"), params: { payment: { amount: "4.10" } }
    expect(flash[:alert]).to include("already marked paid")
    delete manage_ticket_tax_return_path(period: "2026-10", tax: "Sales tax")
    expect(org.sales_tax_remittances).to be_empty
    expect(SalesTaxSetAside.cents(org)).to eq(410)
  end

  it "takes only a tax and a period that are the organization's, and only a web address to open" do
    post manage_ticket_tax_schedules_path, params: { schedule: { tax_name: "Somebody else's tax", agency_name: "Agency", frequency: "monthly", due_day: "20" } }
    expect(flash[:alert]).to eq("That isn't one of your taxes.")
    post manage_ticket_tax_schedules_path, params: { schedule: { tax_name: "Sales tax", agency_name: "Agency", filing_url: "javascript:alert(1)", frequency: "monthly", due_day: "20" } }
    expect(flash[:alert]).to include("Filing url is a web address")
    post manage_ticket_tax_schedules_path, params: { schedule: { tax_name: "Sales tax", agency_name: "", frequency: "monthly", due_day: "45" } }
    expect(flash[:alert]).to include("Couldn't save that")
    expect(org.sales_tax_schedules).to be_empty

    travel_to(Time.zone.local(2026, 11, 12, 12))
    get manage_ticket_tax_return_path(period: "2026-10", tax: "Somebody else's tax")
    expect(response).to redirect_to(manage_ticket_taxes_path)
    expect(flash[:alert]).to eq("That return isn't one of yours.")
    # A monthly tax has no quarter, and a month with nothing taxed has no return.
    get manage_ticket_tax_return_path(period: "2026-Q4", tax: "Sales tax")
    expect(response).to redirect_to(manage_ticket_taxes_path)
    get manage_ticket_tax_return_path(period: "2026-09", tax: "Sales tax")
    expect(response).to redirect_to(manage_ticket_taxes_path)
    # A month that isn't over can't be marked paid from its walk-through.
    travel_to(Time.zone.local(2026, 10, 13, 12))
    post manage_ticket_tax_return_path(period: "2026-10", tax: "Sales tax"), params: { payment: { amount: "4.10" } }
    expect(flash[:alert]).to include("isn't over yet")
    expect(org.sales_tax_remittances).to be_empty
  end

  it "removes what was entered about a tax, and never another organization's" do
    schedule = org.sales_tax_schedules.create!(tax_name: "Sales tax", agency_name: "State Department of Revenue", frequency: "monthly", due_day: 20)
    theirs = create(:organization, :pro).sales_tax_schedules.create!(tax_name: "Sales tax", agency_name: "Elsewhere", frequency: "monthly", due_day: 20)

    delete manage_ticket_tax_schedule_path(theirs)
    expect(response).to have_http_status(:not_found)
    delete manage_ticket_tax_schedule_path(schedule)
    expect(response).to redirect_to(manage_ticket_taxes_path)
    expect(SalesTaxSchedule.all).to contain_exactly(theirs)
  end

  it "forwards the old Ticketing address, and still hands over the CSV" do
    get "/manage/ticketing/taxes?period=2026-10"
    expect(response).to redirect_to("/manage/money/taxes/sales-tax?period=2026-10")
    get "/manage/ticketing/taxes.csv"
    expect(response).to redirect_to("/manage/money/taxes/sales-tax.csv")

    get manage_ticket_taxes_path(format: :csv, year: 2026)
    expect(response.media_type).to eq("text/csv")
    expect(response.body).to include("Sales tax,10.25%", "40.00", "4.10")
    expect(response.headers["Content-Disposition"]).to include("taxes-collected-all-2026-by-sale-date.csv")
  end

  it "turns setting aside off and on in Ticketing settings" do
    get manage_ticketing_settings_section_path(section: "tax")
    expect(response.body).to include("Keep sales tax set aside", "Set aside since October 1, 2026")

    patch manage_ticketing_settings_tax_path, params: { tax: { name: "Sales tax", percent: "10.25", mode: "added", set_aside: "0" } }
    expect(org.reload.sales_tax_set_aside_since).to be_nil
    get manage_ticket_taxes_path(period: "2026-10")
    expect(response.body).to include("Sales tax isn't set aside")

    patch manage_ticketing_settings_tax_path, params: { tax: { name: "Sales tax", percent: "10.25", mode: "added", set_aside: "1" } }
    expect(org.reload.sales_tax_set_aside_since).to eq(Date.new(2026, 10, 13))
  end

  it "never touches another organization's payments" do
    other = create(:organization, :pro)
    theirs = other.sales_tax_remittances.create!(tax_name: "Sales tax", rate_bps: 1025, basis: "sale", period_start: Date.new(2026, 10, 1),
                                                 period_end: Date.new(2026, 10, 31), amount_cents: 100, paid_on: Date.new(2026, 10, 13))

    delete manage_ticket_tax_remittance_path(theirs)
    expect(response).to have_http_status(:not_found)
    expect(theirs.reload).to be_persisted
  end
end
