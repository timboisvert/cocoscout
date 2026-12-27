# frozen_string_literal: true

require "rails_helper"

# Ticketing → Donations (Tim, 2026-12-08): four numbers, the chart every
# money page uses with its Period select, the list with a download, and what
# each production brought in. A donation given by itself is resent and
# refunded from its row; one with an order, from the order's page.
RSpec.describe "The Donations page", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, owner: owner, name: "Lakeview Repertory") }
  let!(:owner_role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) do
    TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview-rep", donations_enabled: true, donations_at_door: true, donation_page: true) }
  end
  let(:carols) { create(:production, organization: org, name: "Carols in the Park") }
  let(:listing) { TicketListing.create!(show: create(:show, production: carols, date_and_time: 6.days.from_now.change(hour: 18)), status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 0, quantity: 300) }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def doc = Nokogiri::HTML(response.body)

  # Dana gives $20.00 with two tickets and covers the fees ($22.00, the
  # organization keeps $20.56); someone gives $10.00 cash at the door; Priya
  # gives $50.00 on the donation page and covers nothing.
  def give_three
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
    order.update!(buyer_name: "Dana Whitfield", buyer_email: "dana@example.com")
    Ticketing::Donations.set!(order, amount_cents: 2_000, covered: true)
    TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_dana", amount_cents: 2_200)
    Ticketing::Donations.record_cash!(listing: listing, amount_cents: 1_000, by: owner)
    purchase = Ticketing::Donations.start_page!(organization: org, amount_cents: 5_000, covered: false)
    purchase.ticket_donations.sole.update!(donor_name: "Priya Raman", donor_email: "priya@example.com")
    TicketPurchaseSettlement.settle!(purchase, payment_intent_id: "pi_priya", amount_cents: 5_000)
    order
  end

  it "says how to start while nothing has been given, and has a card on Ticketing's home once donations are requested" do
    get manage_ticket_donations_path
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-donations-empty]").text.squish).to include("No donations yet.", "Each donation shows here the moment it is given", "Donation settings")

    get manage_ticketing_path
    expect(doc.at_css("a[href='#{manage_ticket_donations_path}']").text.squish).to include("Donations")

    profile.update!(donations_enabled: false)
    get manage_ticketing_path
    expect(doc.at_css("a[href='#{manage_ticket_donations_path}']")).to be_nil
    get manage_ticket_donations_path
    expect(doc.at_css("[data-donations-empty]").text.squish).to include("Request donations at checkout, while you work the door, and on a page of your own.")
  end

  it "shows the four numbers, the chart, the list, and what each production brought in" do
    order = give_three
    get manage_ticket_donations_path
    tiles = doc.css("[data-donation-tiles] > div").map { |tile| tile.text.squish }
    expect(tiles).to eq([ "Given $82.00 3 donations", "You received $78.31 After fees", "Average donation $27.33 What one person gives",
                          "Covered the fees 50% Of the donations paid by card" ])
    chart = doc.at_css("[data-controller='line-chart']")
    expect(JSON.parse(chart["data-line-chart-data-value"])[Date.current.iso8601]).to eq(3)
    expect(chart["data-line-chart-label-value"]).to eq("donations")
    expect(doc.at_css("#donations-period option[selected]").text).to eq("Last 30 Days")

    rows = doc.css("[data-donation-row]").map { |row| row.text.squish }
    expect(rows.size).to eq(3)
    expect(rows.find { |r| r.include?("Dana Whitfield") }).to include("Carols in the Park, with 2 tickets", "Online", "$22.00", "You received $20.56")
    expect(rows.find { |r| r.include?("No name given") }).to include("Carols in the Park", "While working the door, cash", "$10.00", "You received $10.00", "No receipt, no email address", "Refund")
    expect(rows.find { |r| r.include?("Priya Raman") }).to include("The donation page", "Online", "$50.00", "You received $47.75", "Resend the receipt", "Refund")
    expect(doc.at_css("[data-donation-row] a[href='#{manage_ticket_order_path(order)}']").text).to eq("Dana Whitfield")
    expect(doc.css("[data-donations-by-production] li").map { |li| li.text.squish }).to eq([ "The donation page $50.00", "Carols in the Park $32.00" ])
  end

  it "narrows by production, by online or at the door, and by period, and downloads what it shows" do
    give_three
    get manage_ticket_donations_path(production: carols.id, how: "door")
    expect(doc.css("[data-donation-row]").map { |row| row.text.squish }).to contain_exactly(a_string_including("While working the door, cash"))
    expect(doc.css("[data-donation-tiles] > div").first.text.squish).to eq("Given $10.00 1 donation")
    expect(doc.at_css("#donations-production option[selected]").text).to eq("Carols in the Park")

    get manage_ticket_donations_path(production: "page")
    expect(doc.css("[data-donation-row]").map { |row| row.text.squish }).to contain_exactly(a_string_including("Priya Raman"))

    get manage_ticket_donations_path(period: "last_year")
    expect(doc.at_css("[data-donations-list]").text.squish).to include("No donations in this period", "Choose a longer period to look further back.")

    get manage_ticket_donations_path(format: :csv, how: "online")
    expect(response.media_type).to eq("text/csv")
    lines = CSV.parse(response.body)
    expect(lines.first).to eq(DonationsReport::HEADERS)
    expect(lines.drop(1).map { |line| line.values_at(1, 3, 4, 5, 6, 7, 8) })
      .to contain_exactly([ "Priya Raman", "The donation page", "Online", "50.00", "No", "47.75", "Given" ],
                          [ "Dana Whitfield", "Carols in the Park", "Online", "22.00", "Yes", "20.56", "Given" ])
  end

  it "refunds a donation given by itself from its row, and keeps it on the list as refunded" do
    give_three
    cash = org.ticket_donations.find_by!(channel: "door_cash")
    post manage_refund_ticket_donation_path(cash)
    expect(response).to redirect_to(manage_ticket_donations_path)
    expect(flash[:notice]).to eq("$10.00 was refunded to No name given.")

    get manage_ticket_donations_path
    row = doc.at_css("[data-donation-row='#{cash.id}']").text.squish
    expect(row).to include("Refunded", "$10.00 went back")
    expect(row).not_to include("Refund the donation")
    expect(doc.css("[data-donation-tiles] > div").first.text.squish).to eq("Given $72.00 2 donations")
  end

  it "is a report in Reports, under Ticketing, through the one report page, and the page links to it" do
    get manage_reports_path
    expect(doc.css("[data-report='donations']")).to be_empty

    give_three
    get manage_ticket_donations_path
    expect(doc.css("a[href='#{manage_report_donations_path}']")).to be_present

    get manage_reports_path
    expect(doc.css("[data-report-section='ticketing'] [data-report]").map { |r| r["data-report"] }).to include("ticket_buyers", "donations")

    get manage_report_donations_path
    expect(response).to have_http_status(:ok)
    expect(doc.at_css("[data-report-switches]")).to be_present
    expect(response.body).to include("Dana Whitfield", "dana@example.com", "Priya Raman", "Online or at the door", "Download spreadsheet")
    # $22.00, $10.00 cash, and $50.00: given and received for the period.
    expect(response.body).to include("$82.00")

    get manage_report_donations_path(how: "door")
    expect(response.body).not_to include("Priya Raman")

    get manage_report_donations_path(format: :csv)
    expect(response.media_type).to eq("text/csv")
    expect(response.body).to include("Given on,From,Email,For,How,Donated,Fees covered,You received,Status,Order", "priya@example.com")
  end

  it "belongs to another organization's people not at all" do
    give_three
    other = create(:organization, :pro)
    donation = Ticketing::Donations.then do
      TicketingProfile.for(other).update!(enabled: true, slug: "elsewhere", donations_enabled: true, donation_page: true)
      Ticketing::Donations.start_page!(organization: other, amount_cents: 500, covered: false).ticket_donations.sole
    end
    post manage_refund_ticket_donation_path(donation)
    expect(response).to have_http_status(:not_found)
  end
end
