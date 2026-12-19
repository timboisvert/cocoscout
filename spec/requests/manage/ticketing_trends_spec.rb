# frozen_string_literal: true

require "rails_helper"

# Tim, 2026-12-19, of the Sales chart on Manage Ticketing: "a sliding window
# ... to get an idea of things are trending up or down ... a few different
# modes ... remember the one that I selected", how the next dates are selling,
# and when tickets are purchased. "Make sure to do this in an optimized way
# ... cache it and then only update it when a ticket gets sold ... Or a new day."
RSpec.describe "Ticketing sales trends", type: :request do
  let(:password) { "Password123!" }
  let(:manager) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: manager) }
  let(:production) { create(:production, organization: org, name: "Improvised Animorphs") }

  before do
    create(:organization_role, :manager, user: manager, organization: org)
    TicketingProfile.for(org).update!(enabled: true, slug: "starsandgarters")
    post handle_signin_path, params: { email_address: manager.email_address, password: password }
    get manage_path
  end

  def listing_at(time, of: production)
    listing = TicketListing.create!(show: create(:show, production: of, date_and_time: time), status: "on_sale")
    listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 50)
    listing
  end

  def buy(listing, count, at: Time.current)
    travel_to(at) do
      order = TicketCheckout.start!(listing: listing, quantities: { listing.ticket_tiers.first.id.to_s => count.to_s })
      order.update!(buyer_name: "Dana Scully", buyer_email: "dana@example.com")
      TicketOrderSettlement.settle!(order)
      order
    end
  end

  def page = Nokogiri::HTML(response.body)

  it "draws a rolling window by default, remembers the view chosen, and sets this month beside last" do
    show = listing_at(20.days.from_now.change(hour: 20))
    buy(show, 1, at: 70.days.ago)
    buy(show, 4, at: 40.days.ago)
    buy(show, 6, at: 10.days.ago)
    buy(show, 3, at: 2.days.ago)

    get manage_ticketing_path(period: "last_90_days")
    expect(page.at_css("[data-sales-chart]")["data-sales-chart"]).to eq("rolling_30")
    expect(page.at_css("#ticketing-chart option[selected]").text).to eq("Rolling 30 days")
    expect(page.at_css("[data-chart-headline]").text).to eq("9 sold in the 30 days to today, up 125% from 4 in the 30 days before")
    data = JSON.parse(page.at_css("[data-controller='line-chart']")["data-line-chart-data-value"])
    expect(data[Date.current.iso8601]).to eq(9)
    expect(data[(Date.current - 31).iso8601]).to eq(4)

    # Week by week, kept with the account: the next visit, with no choice in the address, opens on it.
    get manage_ticketing_path(chart: "weekly")
    expect(page.at_css("[data-sales-chart]")["data-sales-chart"]).to eq("weekly")
    expect(manager.reload.page_choices).to eq("ticketing_chart" => "weekly")
    get manage_ticketing_path
    chart = page.at_css("[data-controller='line-chart']")
    expect(chart["data-line-chart-kind-value"]).to eq("bar")
    expect(chart["data-line-chart-unit-value"]).to eq("week")
    weeks = JSON.parse(chart["data-line-chart-data-value"])
    expect(weeks.keys).to all(satisfy { |key| Date.parse(key) == Date.parse(key).beginning_of_week })
    expect(weeks.values.sum).to eq(14)
    expect(weeks.keys.first).to eq((Date.current - 70).beginning_of_week.iso8601)
    this_week = Date.current.beginning_of_week
    expect(chart["data-line-chart-projected-from-value"]).to eq(this_week.iso8601)
    expect(page.at_css("[data-chart-headline]").text).to eq("#{weeks[this_week.iso8601]} sold so far this week. The week before had #{weeks[(this_week - 7).iso8601].to_i}.")

    get manage_ticketing_path(chart: "months")
    chart = page.at_css("[data-controller='line-chart']")
    this_month = JSON.parse(chart["data-line-chart-data-value"])
    expect(this_month.keys.first).to eq(Date.current.beginning_of_month.iso8601)
    expect(this_month[Date.current.iso8601]).to be_an(Integer)
    expect(this_month[Date.current.end_of_month.iso8601]).to be_nil unless Date.current == Date.current.end_of_month
    expect(chart["data-line-chart-compare-label-value"]).to eq(Date.current.prev_month.strftime("%B"))
    expect(page.at_css("[data-chart-headline]").text).to start_with("#{this_month[Date.current.iso8601]} sold by #{Date.current.strftime('%B %-d')}.")

    # Anything else in the address is taken as the default, and saved as it.
    get manage_ticketing_path(chart: "nonsense")
    expect(page.at_css("[data-sales-chart]")["data-sales-chart"]).to eq("rolling_30")
  end

  it "sets each date in the coming week against its production's past dates at the same time before the show" do
    past = [ 30, 23, 16 ].map { |days| listing_at(days.days.ago.change(hour: 20)) }
    past.each { |listing| buy(listing, 10, at: listing.show.date_and_time - 2.days) }
    past.each { |listing| buy(listing, 6, at: listing.show.date_and_time - 2.hours) }
    soon = listing_at(1.day.from_now.change(hour: 20))
    buy(soon, 3)
    fresh = listing_at(2.days.from_now.change(hour: 19), of: create(:production, organization: org, name: "Laugh Along Live"))
    far = listing_at(12.days.from_now.change(hour: 20))

    # Not on the page until chosen: everything is in the Sales card's chart area.
    get manage_ticketing_path
    expect(page.at_css("[data-pace]")).to be_nil
    get manage_ticketing_path(chart: "pace")
    expect(page.at_css("[data-sales-chart] + [data-pace]")).to be_present
    rows = page.css("[data-pace-row]")
    expect(rows.map { |row| row["data-pace-row"].to_i }).to eq([ soon.id, fresh.id ])
    expect(rows.first.text.squish).to include("Improvised Animorphs", "Tomorrow, 8:00 PM", "3 of 50", "Behind usual (10 by now)")
    expect(rows.first["data-standing"]).to eq("behind")
    expect(rows.first.at_css("[data-usual-mark]")).to be_present
    expect(rows.last.text.squish).to include("Laugh Along Live", "0 of 50", "Nothing to compare yet")
    expect(rows.last.at_css("[data-usual-mark]")).to be_nil
    expect(response.body).not_to include("data-pace-row=\"#{far.id}\"")

    buy(soon, 9)
    get manage_ticketing_path(chart: "pace")
    expect(page.at_css("[data-pace-row='#{soon.id}']")["data-standing"]).to eq("ahead")
  end

  it "says when tickets are purchased: how far ahead, the weekday, and the busiest hours" do
    show = listing_at(10.days.from_now.change(hour: 20))
    friday = Date.current.prev_occurring(:friday)
    buy(show, 8, at: friday.in_time_zone.change(hour: 18, min: 30))
    buy(show, 4, at: (friday - 1).in_time_zone.change(hour: 10))

    get manage_ticketing_path(period: "last_30_days", chart: "timing")
    expect(page.at_css("[data-chart-headline]").text).to eq("Last 30 Days, 12 tickets.")
    expect(page.at_css("#ticketing-chart option[selected]").text).to eq("When tickets are purchased")
    card = page.at_css("[data-timing]")
    expect(card.text.squish).to include("How far ahead", "15 days or more", "Day of the week")
    expect(card.at_css("[data-timing-busiest]").text).to eq("Most are purchased between 6 PM and 8 PM.")
    expect(card.css("[data-timing-weekdays] > div")[5]["title"]).to eq("Friday: 8 tickets")
  end

  it "reads the sales once and keeps them until something sells, an order changes, or a day passes" do
    store = ActiveSupport::Cache::MemoryStore.new
    allow(Rails).to receive(:cache).and_return(store)
    show = listing_at(5.days.from_now.change(hour: 20))
    buy(show, 2)

    trends = -> { TicketingTrends.new(org).chart("rolling_7").data[Date.current.iso8601] }
    expect(trends.call).to eq(2)
    reads = 0
    counter = ->(*, payload) { reads += 1 if payload[:sql].include?('"ticket_orders"."paid_at" AS "ticket_orders_paid_at"') }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { expect(trends.call).to eq(2) }
    expect(reads).to eq(0)

    buy(show, 3, at: 1.second.from_now)
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record") { expect(trends.call).to eq(5) }
    expect(reads).to eq(1)
  end

  it "draws nothing for an organization that has sold nothing" do
    get manage_ticketing_path
    expect(page.at_css("[data-sales-chart]")).to be_nil
    expect(page.at_css("[data-timing]")).to be_nil
  end
end
