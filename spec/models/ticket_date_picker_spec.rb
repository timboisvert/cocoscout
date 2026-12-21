# frozen_string_literal: true

require "rails_helper"

# Choosing a date on ticket pages (Tim, 2026-11-28): which layout, how the
# months read, and what each time says about its seats.
RSpec.describe TicketDatePicker do
  let(:org) { create(:organization, :pro) }
  let(:production) { create(:production, organization: org) }
  let(:start) { 10.days.from_now.change(hour: 19, min: 30) }

  def date(at, seats: 50)
    listing = TicketListing.create!(show: create(:show, production: production, date_and_time: at), status: "on_sale")
    listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: seats)
    listing
  end

  describe ".shows_label" do
    it "always says the word, never a bare number" do
      expect(described_class.shows_label(1)).to eq("1 show")
      expect(described_class.shows_label(4)).to eq("4 shows")
      expect(described_class.shows_label(0)).to eq("0 shows")
    end
  end

  # The ticket page opens on the rail only when no date came in the link and
  # two or more dates are in the next two weeks (Tim, 2026-11-30).
  describe "#rail_open?" do
    it "needs no date in the link and two dates within two weeks" do
      soon = [ date(3.days.from_now), date(9.days.from_now), date(40.days.from_now) ]
      expect(described_class.new(soon, selected: soon.first).rail_open?(dated: false)).to be(true)
      expect(described_class.new(soon, selected: soon.first).rail_open?(dated: true)).to be(false)

      one_soon = [ soon.first, soon.last ]
      expect(described_class.new(one_soon, selected: one_soon.first).rail_open?(dated: false)).to be(false)
      far = [ date(30.days.from_now), date(31.days.from_now) ]
      expect(described_class.new(far, selected: far.first).rail_open?(dated: false)).to be(false)
    end
  end

  describe "#layouts" do
    it "is a single tile for one date, wherever it shows" do
      one = [ date(start) ]
      expect(described_class.new(one, selected: one.first).layouts).to eq([ :single ])
    end

    it "is the rail for several dates, at every width (Tim, 2026-11-30: no month calendar)" do
      many = [ date(start), date(start + 7.days) ]
      expect(described_class.new(many, selected: many.first).layouts).to eq([ :rail ])
    end

    it "is nothing with no dates" do
      expect(described_class.new([], selected: nil).layouts).to eq([])
    end
  end

  it "groups times into days and days into months, with each month's count of shows" do
    listings = [ date(start), date(start + 3.hours), date(start + 7.days), date(start + 40.days) ]
    picker = described_class.new(listings, selected: listings.second)

    first = picker.months.first
    expect(first.days.first.slots.size).to eq(2)
    expect(picker.months.sum(&:show_count)).to eq(4)
    expect(picker.selected_month).to eq(first)
  end

  it "marks a time few-left or sold out, and a day sold out when every time is" do
    few = date(start, seats: 2)
    gone = date(start + 1.day, seats: 1)
    create(:ticket, ticket_order: create(:ticket_order, ticket_listing: gone, status: "paid", expires_at: nil), ticket_tier: gone.ticket_tiers.first)
    picker = described_class.new([ few, gone ], selected: few)

    few_slot, gone_slot = picker.slots
    expect(few_slot).to have_attributes(state: :few, left: 2, note: "Only 2 left")
    expect(gone_slot).to be_sold_out
    # The day after may be in the next month (it was on 2026-12-21: December 31 and January 1).
    expect(picker.months.flat_map(&:days).last).to be_sold_out
  end

  it "offers weekday filters only past 30 dates on more than one weekday, Monday first" do
    weekly = Array.new(31) { |i| date(start + (i * 7).days) }
    expect(described_class.new(weekly, selected: weekly.first).weekday_filters).to eq([])

    nightly = Array.new(31) { |i| date(start + i.days) }
    filters = described_class.new(nightly, selected: nightly.first).weekday_filters
    expect(filters).to match_array(0..6)
    expect(filters.first).to eq(1)
    expect(filters.last).to eq(0)

    expect(described_class.new(nightly.first(30), selected: nightly.first).weekday_filters).to eq([])
  end
end
