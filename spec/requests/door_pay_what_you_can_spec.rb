# frozen_string_literal: true

require "rails_helper"

# Pay what you can at the door (Tim, 2026-12-19): the person working the
# door chooses the amount with the buyer, from the same amounts; cash can be
# what they paid in all, split evenly with the odd cents on the first ticket;
# the minimum holds, and less is a comp; a card with no amount leaves the
# choice to the buyer's own phone.
RSpec.describe "Pay what you can at the door", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, pwyc_enabled: true) } }
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: create(:production, organization: org), date_and_time: 2.hours.from_now)) }
  let!(:tier) { listing.ticket_tiers.create!(name: "Pay what you can", pricing: "pay_what_you_can", price_cents: 500, quantity: 60) }

  def doc = Nokogiri::HTML(response.body)

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  it "asks how much for each ticket, from the same amounts" do
    get door_path(listing)
    row = doc.at_css("[data-door-sell-target='row']")
    expect(row["data-pwyc"]).to eq("1")
    expect(row.text.squish).to include("Minimum $5.00")
    box = doc.at_css("[data-door-pwyc]")
    expect(box.css("[data-door-sell-target='pwycButton']").map { |b| b.text.squish }).to eq([ "$10", "$20", "$30" ])
    expect(box.text.squish).to include("How much for each ticket?", "Or, for cash, what they paid in all", "The minimum is $5.00 for each ticket; less is a comp.")
  end

  it "records what they paid in all in cash, split evenly with the odd cents on the first" do
    post door_sell_path(listing), params: { quantities: { tier.id.to_s => "3" }, kind: "cash", pwyc_cash_total: "27.01" }
    order = listing.ticket_orders.last
    expect(order.tickets.order(:id).pluck(:price_cents)).to eq([ 901, 900, 900 ])
    expect(flash[:notice]).to include("Sold 3 at the door — collect $27.01 cash.")
  end

  it "takes the amount for each ticket in cash" do
    post door_sell_path(listing), params: { quantities: { tier.id.to_s => "2" }, kind: "cash", pwyc_amount: "20" }
    expect(listing.ticket_orders.last.tickets.pluck(:price_cents)).to eq([ 2_000, 2_000 ])
  end

  it "holds cash to the minimum, and says less is a comp" do
    post door_sell_path(listing), params: { quantities: { tier.id.to_s => "2" }, kind: "cash", pwyc_cash_total: "8" }
    expect(flash[:alert]).to eq("The minimum is $5.00 for each ticket, $10.00 for 2. Issue a comp for less.")
    expect(listing.ticket_orders).to be_empty
  end

  it "refuses a cash amount under $1.00 for each ticket when there is no minimum" do
    tier.update!(price_cents: 0)
    post door_sell_path(listing), params: { quantities: { tier.id.to_s => "2" }, kind: "cash", pwyc_cash_total: "1.50" }
    expect(flash[:alert]).to eq("Enter $0.00 or at least $1.00 for each ticket, $2.00 for 2.")
    expect(listing.ticket_orders).to be_empty
  end

  context "when prices are shown before taxes and fees, and tickets are taxed 10% on top" do
    before do
      profile.update!(price_display: "base")
      rate = org.tax_rates.create!(name: "City", rate_bps: 1_000)
      org.tax_rules.create!(money_kind: "tickets", mode: "added", tax_rate_ids: [ rate.id ])
    end

    it "adds cash's tax to an amount for each ticket, and gives the buttons the rate" do
      get door_path(listing)
      row = doc.at_css("[data-door-sell-target='row']")
      expect([ row["data-pwyc-rates"], row["data-pwyc-cash-rates"] ]).to eq([ "[1000]", "[1000]" ])

      post door_sell_path(listing), params: { quantities: { tier.id.to_s => "2" }, kind: "cash", pwyc_amount: "20" }
      order = listing.ticket_orders.last
      expect(order.tickets.pluck(:price_cents, :tax_cents)).to eq([ [ 2_000, 200 ], [ 2_000, 200 ] ])
      expect(order.total_cents).to eq(4_400)
    end

    it "holds the tax inside what they paid in all" do
      post door_sell_path(listing), params: { quantities: { tier.id.to_s => "2" }, kind: "cash", pwyc_cash_total: "44" }
      order = listing.ticket_orders.last
      expect(order.tickets.pluck(:price_cents, :tax_cents)).to eq([ [ 2_200, 200 ], [ 2_200, 200 ] ])
      expect(order.total_cents).to eq(4_400)
    end

    it "holds the tax inside an amount for each ticket when cash holds its tax" do
      profile.update!(cash_tax: "included")
      get door_path(listing)
      expect(doc.at_css("[data-door-sell-target='row']")["data-pwyc-cash-rates"]).to eq("[]")
      post door_sell_path(listing), params: { quantities: { tier.id.to_s => "1" }, kind: "cash", pwyc_amount: "22" }
      expect(listing.ticket_orders.last.total_cents).to eq(2_200)
    end
  end

  it "asks for an amount before a cash sale" do
    post door_sell_path(listing), params: { quantities: { tier.id.to_s => "1" }, kind: "cash" }
    expect(flash[:alert]).to eq("Enter what they paid in all.")
  end

  it "comps at the minimum's price, nothing paid" do
    post door_sell_path(listing), params: { quantities: { tier.id.to_s => "1" }, kind: "comp" }
    ticket = listing.ticket_orders.last.tickets.first
    expect([ ticket.price_cents, ticket.discount_cents ]).to eq([ 500, 500 ])
  end

  it "holds a card sale at the amount chosen, or leaves the choice to their phone" do
    post door_sell_path(listing), params: { quantities: { tier.id.to_s => "2" }, kind: "card", pwyc_amount: "10" }
    order = listing.ticket_orders.last
    expect(order.tickets.pluck(:price_cents)).to eq([ 1_000, 1_000 ])
    expect(order.reload.total_cents).to eq(2_000)

    post door_sell_path(listing), params: { quantities: { tier.id.to_s => "1" }, kind: "card" }
    expect(PayWhatYouCanCheckout.new(listing.ticket_orders.last).state).to eq(:choose)
  end

  it "asks for the amount before Tap to Pay" do
    post door_sell_path(listing), params: { quantities: { tier.id.to_s => "1" }, kind: "tap" }
    expect(flash[:alert]).to eq("Choose how much for each ticket first.")
  end

  it "records offline cash at the total the phone sent" do
    door = TicketDoor.new(listing, owner)
    order = door.sell({ tier.id.to_s => 2 }, kind: "cash", already_in: true, at: 5.minutes.ago, pwyc_total_cents: 3_001)
    expect(order.tickets.order(:id).pluck(:price_cents)).to eq([ 1_501, 1_500 ])
    expect(door.sell({ tier.id.to_s => 1 }, kind: "cash", already_in: true, at: 1.minute.ago).tickets.first.price_cents).to eq(500)
  end
end
