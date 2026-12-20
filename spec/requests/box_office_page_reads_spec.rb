# frozen_string_literal: true

require "rails_helper"

# The box office read each date's seats, taxes, prices, and rooms again, about
# 6,000 queries for 200 dates (Tim, 2026-12-16). Ticketing::PageReads reads
# them once for the page, and has to say exactly what each date says alone.
RSpec.describe "The box office page's reads", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:location) { create(:location, organization: org, name: "The Lodge") }
  let(:production) { create(:production, organization: org, name: "Boylesque") }

  def date(days, production: self.production, quantity: 10)
    show = create(:show, production: production, location: location, date_and_time: days.days.from_now.change(hour: 19))
    create(:ticket_listing, show: show).tap { |listing| create(:ticket_tier, ticket_listing: listing, name: "General", price_cents: 2_000, quantity: quantity) }
  end

  it "says what each date says on its own: seats, taxes, and prices" do
    setup = ProductionTicketing.create!(production: production, organization: org, enabled: true)
    TicketPriceRule.create!(organization: org, production_ticketing: setup, condition: "days_out_at_most", days: 10, threshold: 0, change_kind: "amount", change_value: 500, position: 0)
    plain = date(40)
    raised = date(5)
    full = date(6, quantity: 1)
    create(:ticket_order, ticket_listing: full, status: "paid").then { |order| create_ticket(order, full) }
    held = date(41, quantity: 2)
    TicketQuantityHold.create!(organization: org, ticket_listing: held, owner: org, quantity: 2)
    other = date(42, production: create(:production, organization: org))
    city, gone = [ 1_025, 300 ].map.with_index { |bps, i| org.tax_rates.create!(name: "Rate #{i}", rate_bps: bps) }
    org.tax_rules.create!(money_kind: "tickets", mode: "added", tax_rate_ids: [ city.id, gone.id ])
    org.tax_rules.create!(money_kind: "tickets", mode: "included", applies_to: other, tax_rate_ids: [ city.id ])
    gone.update!(archived_at: Time.current)

    helpers = ApplicationController.helpers
    says = lambda do |listing|
      tier = listing.ticket_tiers.first
      [ listing.inventory.remaining, listing.inventory.sold_out?, helpers.public_listing_note(listing), helpers.listing_from_price_cents(listing),
        TaxCalculator.for_ticket(listing, tier, 2_000).to_h ]
    end
    ids = [ plain, raised, full, held, other ].map(&:id)
    alone = ids.index_with { |id| says.call(TicketListing.find(id)) }
    together = Ticketing::PageReads.load(TicketListing.where(id: ids).to_a).to_h { |listing| [ listing.id, says.call(listing) ] }

    expect(together).to eq(alone)
    expect([ alone[full.id][1], alone[held.id][0] ]).to eq([ true, 0 ])
    expect(alone[raised.id][3]).to be > alone[plain.id][3]
    expect(alone[other.id].last[:mode]).to eq("included")
  end

  it "makes no more queries for more dates" do
    8.times { |i| date(10 + i) }
    get tickets_box_office_path(org: profile.slug)
    few = count_queries { get tickets_box_office_path(org: profile.slug) }
    12.times { |i| date(30 + i) }
    many = count_queries { get tickets_box_office_path(org: profile.slug) }

    expect(response.body.scan("The Lodge").size).to be >= 20
    expect(many).to be <= few + 2
  end

  def create_ticket(order, listing)
    order.tickets.create!(ticket_listing: listing, ticket_tier: listing.ticket_tiers.first, status: "valid", price_cents: 2_000)
  end

  # A box office with a long run was one page of every date, 22 screens on
  # a phone (Tim, 2026-12-20).
  describe "the full list of dates, a page at a time" do
    before { 35.times { |i| date(i + 2) } }

    it "shows the next 30, says how many are left, and shows more on request" do
      get tickets_box_office_path(org: "starsandgarters")
      expect(response.body.scan("data-turbo-frame=\"_top\"").size).to eq(30)
      expect(response.body).to include("Show more dates", "5 more dates after that.", "dates=2")

      get tickets_box_office_path(org: "starsandgarters", dates: 2)
      expect(response.body.scan("data-turbo-frame=\"_top\"").size).to eq(35)
      expect(response.body).not_to include("Show more dates")
    end

    it "finishes the day the thirtieth date falls on" do
      late = Show.joins(:production).where(productions: { organization_id: org.id }).order(:date_and_time).offset(29).first
      2.times { |i| create(:ticket_listing, show: create(:show, production: production, location: location, date_and_time: late.date_and_time + (i + 1).hours)).tap { |l| create(:ticket_tier, ticket_listing: l, price_cents: 2_000) } }
      get tickets_box_office_path(org: "starsandgarters")
      expect(response.body.scan("data-turbo-frame=\"_top\"").size).to eq(32)
    end
  end
end
