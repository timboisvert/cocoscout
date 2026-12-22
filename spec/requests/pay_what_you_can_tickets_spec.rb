# frozen_string_literal: true

require "rails_helper"

# A date priced Pay what you can, as a buyer sees it (Tim, 2026-12-19):
# the ticket page asks how many and what they'd like to pay for each, with
# nothing chosen; checkout shows the amount and, when the organization
# passes fees on, two buttons with neither chosen; a buyer who arrives
# without an amount chooses it first; Pay waits for each choice.
RSpec.describe "Pay what you can tickets", type: :request do
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview-rep", pwyc_enabled: true) } }
  let(:production) { create(:production, organization: org, name: "Community Night") }
  let(:listing) { TicketListing.create!(show: create(:show, production: production, date_and_time: 6.days.from_now.change(hour: 19)), status: "on_sale") }
  let!(:tier) do
    listing.ticket_tiers.create!(name: "Pay what you can", pricing: "pay_what_you_can", price_cents: 500, quantity: 60,
                                 description: "Every seat is the same. Pay what works for you.")
  end

  def doc = Nokogiri::HTML(response.body)
  def box = doc.at_css("[data-checkout-target='pwyc']")

  def pay(order)
    travel 5.seconds do
      post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Dana Whitfield", buyer_email: "dana@example.com" }, as: :json
    end
  end

  # Tim, 2026-12-22: the minimum "should only show up as an error message!
  # Otherwise you're just encouraging people to pay less."
  it "names the way wherever the date is listed, never Free and never its minimum" do
    expect(ApplicationController.helpers.listing_from_price_text(listing, ApplicationController.helpers.listing_from_price_cents(listing))).to eq("Pay what you can")
    tier.update!(price_cents: 0)
    expect(ApplicationController.helpers.listing_from_price_text(listing.reload, 0, word: "from")).to eq("Pay what you can")

    get tickets_box_office_path(org: "lakeview-rep")
    expect(response.body).to include("Pay what you can")
    expect(response.body).not_to include("Free")
  end

  it "leaves a put-away ticket type off the public pages" do
    put_away = listing.ticket_tiers.create!(name: "Balcony", price_cents: 4_000, put_away: true)
    get tickets_event_path(org: "lakeview-rep", event: listing.slug)
    expect(response.body).not_to include(put_away.name)
    expect(ApplicationController.helpers.listing_public_tiers(listing.reload).map(&:name)).to eq([ "Pay what you can" ])
  end

  it "asks how many and what to pay on the ticket page, with nothing chosen and no code field" do
    get tickets_event_path(org: "lakeview-rep", event: listing.slug)

    picker = doc.at_css("[data-controller='pwyc-picker']")
    expect(picker).to be_present
    expect(picker.text.squish).to include("Pay what you can", "Every seat is the same. Pay what works for you.",
                                          "What would you like to pay for each ticket?")
    expect(picker.text).not_to match(/minimum|\$5\.00|or more/i)
    expect(picker.at_css("[data-pwyc-picker-target='other']")["placeholder"]).to eq("0.00")
    expect(picker.css("[data-pwyc-picker-target='choice']").map { |b| b.text.squish }).to eq([ "$10", "$20", "$30" ])
    expect(picker.css("button").map { |b| b.text.squish }).to include("Another amount")
    expect(response.body).not_to include("Have a code?")
  end

  it "holds the tickets at the amount from the ticket page and asks about the fees at checkout" do
    post tickets_start_checkout_path(org: "lakeview-rep", event: listing.slug), params: { quantities: { tier.id => "2" }, pwyc_amount: "20.00" }
    order = listing.ticket_orders.last
    expect(response).to redirect_to(tickets_checkout_path(token: order.token))
    expect(order.tickets.pluck(:price_cents)).to eq([ 2_000, 2_000 ])

    get tickets_checkout_path(token: order.token)
    expect(response.body).to include("2 × Pay what you can, $20.00 each")
    expect(box["data-waiting"]).to eq("Choose one of the two buttons above.")
    expect(box.css("button").map { |b| b.text.squish }).to eq([ "Change amount", "Pay $40.00", "Pay $42.53 and cover the fees" ])

    pay(order)
    expect(response.parsed_body["error"]).to eq("Choose one of the two buttons first.")

    patch tickets_checkout_amount_path(token: order.token), params: { covered: true }, as: :json
    expect(response.parsed_body).to include("total_cents" => 4_253, "pwyc_waiting" => "")
  end

  # Tim, 2026-12-22: "I don't have any way of going back."
  it "keeps the chosen amount on the checkout with a way to change it" do
    post tickets_start_checkout_path(org: "lakeview-rep", event: listing.slug), params: { quantities: { tier.id => "2" }, pwyc_amount: "20.00" }
    order = listing.ticket_orders.last
    patch tickets_checkout_amount_path(token: order.token), params: { covered: false }, as: :json

    get tickets_checkout_path(token: order.token)
    expect(box.text.squish).to include("You chose $20.00 for each ticket.", "Change amount")

    patch tickets_checkout_amount_path(token: order.token), params: { change: true }, as: :json
    again = Nokogiri::HTML(response.parsed_body["pwyc_html"])
    expect(again.text.squish).to include("What would you like to pay for each ticket?")
    expect(again.css("button").map { |b| b.text.squish }).to eq([ "$10", "$20", "$30", "Another amount", "Pay this amount" ])
    expect(response.parsed_body["pwyc_waiting"]).to eq("Choose what you would like to pay for each ticket above.")
    expect(order.reload.tickets.pluck(:price_cents)).to eq([ 2_000, 2_000 ])

    patch tickets_checkout_amount_path(token: order.token), params: { amount: "30" }, as: :json
    expect(order.reload.tickets.pluck(:price_cents)).to eq([ 3_000, 3_000 ])
    expect(response.parsed_body["pwyc_waiting"]).to eq("Choose one of the two buttons above.")
  end

  it "takes another amount typed on the ticket page" do
    post tickets_start_checkout_path(org: "lakeview-rep", event: listing.slug), params: { quantities: { tier.id => "1" }, pwyc_other: "12.50" }
    expect(listing.ticket_orders.last.tickets.pluck(:price_cents)).to eq([ 1_250 ])
  end

  it "sends a buyer back to the ticket page for an amount under the minimum" do
    post tickets_start_checkout_path(org: "lakeview-rep", event: listing.slug), params: { quantities: { tier.id => "1" }, pwyc_other: "3" }
    expect(response).to redirect_to(tickets_event_path(org: "lakeview-rep", event: listing.slug))
    expect(flash[:alert]).to eq("Enter an amount of at least $5.00.")
  end

  it "asks a buyer who arrived without an amount to choose one first" do
    order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "2" })

    get tickets_checkout_path(token: order.token)
    expect(box["data-waiting"]).to eq("Choose what you would like to pay for each ticket above.")
    expect(box.css("button").map { |b| b.text.squish }).to eq([ "$10", "$20", "$30", "Another amount", "Pay this amount" ])
    expect(response.body).to include("2 × Pay what you can, amount not chosen yet")

    pay(order)
    expect(response.parsed_body["error"]).to eq("Choose what you would like to pay for each ticket first.")

    patch tickets_checkout_amount_path(token: order.token), params: { amount: "4" }, as: :json
    expect(response.parsed_body["error"]).to eq("Enter an amount of at least $5.00.")

    patch tickets_checkout_amount_path(token: order.token), params: { amount: "15" }, as: :json
    expect(response.parsed_body["total_cents"]).to eq(3_000)
    expect(response.parsed_body["pwyc_waiting"]).to eq("Choose one of the two buttons above.")
  end
end
