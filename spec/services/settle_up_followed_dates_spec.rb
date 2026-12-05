# frozen_string_literal: true

require "rails_helper"

# A date that follows another organization's contract is sold and settled by
# that organization. The organization it's booked for was told it had a day
# to settle up for it (Tim, 2026-12-04: The Holly Problem, for a date Stars &
# Garters sells).
RSpec.describe "A date that follows another organization's contract, in Money" do
  let(:venue) { create(:organization, :pro, name: "Stars & Garters") }
  let(:venue_production) { create(:production, organization: venue, production_type: "third_party", name: "The Holly Problem") }
  let(:org) { create(:organization, :pro, name: "The Holly Problem") }
  let(:production) { create(:production, organization: org) }
  let(:night) { 3.days.ago.change(hour: 20) }
  let(:day) { SettlementDay.day_for(org, night) }
  let!(:theirs) { create(:show, production: venue_production, date_and_time: night) }
  let!(:followed) { create(:show, production: production, linked_show: theirs, following_contract: true, date_and_time: night) }

  it "is not a day to settle, or a show needing financials, for the organization it's booked for" do
    expect(SettleUp.open_dates(org)).to be_empty
    expect(SettleUp.to_settle(org)).to be_empty
    expect(SettleUp.day(org, day).any?).to be(false)
    expect(SettleUp.dates(org, (day - 7)..(day + 7))).to be_empty
    expect(MoneyTodoService.shows_awaiting_financials([ production ])).to be_empty
    expect(MoneyTodoService.awaiting_financials?(followed)).to be(false)
  end

  it "is still a day to settle for the organization that sells it" do
    expect(SettleUp.open_dates(venue)).to eq([ SettlementDay.day_for(venue, night) ])
    expect(MoneyTodoService.shows_awaiting_financials([ venue_production ])).to contain_exactly(theirs)
  end

  it "leaves the organization's own date on the same night a day to settle" do
    own = create(:show, production: production, date_and_time: night + 2.hours)

    expect(SettleUp.open_dates(org)).to eq([ day ])
    expect(SettleUp.day(org, day).shows.map(&:show)).to contain_exactly(own)
    expect(MoneyTodoService.shows_awaiting_financials([ production ])).to contain_exactly(own)
  end

  it "counts once the organization sells its own tickets for the date" do
    create(:ticket_listing, organization: org, show: followed)

    expect(SettleUp.open_dates(org)).to eq([ day ])
    expect(MoneyTodoService.shows_awaiting_financials([ production ])).to contain_exactly(followed)
    expect(MoneyTodoService.awaiting_financials?(followed.reload)).to be(true)
  end

  it "counts once the organization has entered numbers for the date" do
    followed.create_show_financials!(revenue_type: "ticket_sales")

    expect(SettleUp.open_dates(org)).to eq([ day ])
    expect(MoneyTodoService.shows_awaiting_financials([ production ])).to contain_exactly(followed)
  end
end
