# frozen_string_literal: true

require "rails_helper"

# Reports' Contracts group (Tim, 2026-12-11): contract money by date and by
# contract, every contract payment, and contract dates by room. Contract
# money is Contract#money_summary for the period, so a flat deal's money is
# its payments, on the day each is for, once that day has come or it's paid.
RSpec.describe "Reports: contracts", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner) }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:production) { create(:production, organization: org, production_type: "third_party", name: "Bootleg") }
  let(:location) { create(:location, organization: org, name: "Main Stage") }
  let!(:contract) { create(:contract, :active, organization: org, production: production, contractor_name: "Dan Feltey") }
  let(:last_month) { Date.current.beginning_of_month.prev_month }

  before do
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    night = last_month.change(day: 10).in_time_zone.change(hour: 20)
    rental = create(:space_rental, contract: contract, location: location, starts_at: night, ends_at: night + 2.hours)
    create(:show, production: production, space_rental: rental, date_and_time: night, event_type: "rehearsal")
    create(:contract_payment, :paid, contract: contract, amount: 300, direction: "incoming", due_date: last_month.change(day: 10),
                                     paid_date: last_month.change(day: 12), description: "Rental fee")
    create(:contract_payment, contract: contract, amount: 50, direction: "outgoing", due_date: last_month.change(day: 11), description: "Booth tech")
    create(:contract_payment, contract: contract, amount: 999, direction: "incoming", due_date: 2.months.from_now.to_date, description: "Next season")
    # A draft is never in a report.
    create(:contract, organization: org, production: production, contractor_name: "Half Baked")
  end

  it "lists the Contracts group in Reports" do
    get manage_reports_path
    expect(response.body).to include("Contract Money by Date").and include("Contract Payments").and include("Contract Dates by Room")
    expect(response.body).to include(manage_report_contract_money_by_contract_path)
  end

  it "adds up contract money by month, nothing ahead of today" do
    get manage_report_contract_money_by_date_path(period: "last-12-months", grain: "month")
    expect(response).to have_http_status(:ok)
    body = response.body
    expect(body).to include(last_month.strftime("%B %Y"))
    expect(body).to include("$300.00").and include("$50.00").and include("$250.00")
    expect(body).not_to include("$999.00")
    expect(body).to include("data-controller=\"line-chart\"")
  end

  it "shows each contract's money, or each contractor's" do
    get manage_report_contract_money_by_contract_path(period: "last-12-months")
    expect(response.body).to include("Bootleg (Dan Feltey)").and include("$250.00")
    expect(response.body).not_to include("Half Baked")

    get manage_report_contract_money_by_contract_path(period: "last-12-months", view: "contractor")
    expect(response.body).to include("Dan Feltey").and include("$250.00")
  end

  it "lists every payment due in the period and where it stands, filtered" do
    get manage_report_contract_payments_path(period: last_month.strftime("%Y-%m"))
    body = response.body
    expect(body).to include("Rental fee").and include("Paid #{last_month.change(day: 12).strftime('%B %-d')}")
    expect(body).to include("Booth tech").and include("Overdue")
    expect(body).not_to include("Next season")

    get manage_report_contract_payments_path(period: last_month.strftime("%Y-%m"), direction: "out")
    expect(response.body).to include("Booth tech")
    expect(response.body).not_to include("Rental fee")

    get manage_report_contract_payments_path(period: last_month.strftime("%Y-%m"), state: "paid", format: :csv)
    expect(response.body).to include("Rental fee")
    expect(response.body).not_to include("Booth tech")
  end

  it "counts each room's dates by kind of event" do
    get manage_report_contract_dates_by_room_path(period: "last-12-months")
    body = response.body
    expect(body).to include("Main Stage").and include("Rehearsals")
  end

  it "is not for someone on one production's team" do
    member = create(:user, password: password)
    create(:organization_role, user: member, organization: org, company_role: "member")
    create(:production_permission, user: member, production: production)
    get signout_path
    post handle_signin_path, params: { email_address: member.email_address, password: password }
    post set_organization_path(id: org.id)

    get manage_report_contract_money_by_date_path
    expect(response).to have_http_status(:found)
    get manage_report_contract_payments_path
    expect(response).to have_http_status(:found)
  end
end
