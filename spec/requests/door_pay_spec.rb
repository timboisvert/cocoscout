# frozen_string_literal: true

require "rails_helper"

# Scan to pay with no connection (Tim, 2026-12-11): the pay link a phone
# working the door makes itself, signed with the date's key from its saved
# guest list (DoorPay), opened on the buyer's own phone.
RSpec.describe "Scan to pay with no connection", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let(:production) { create(:production, organization: org, name: "Rising Stars") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true) } }
  let(:bottle) { create(:ticket_product, organization: org, name: "Champagne bottle", price_cents: 4_500) }
  let!(:setup) { ProductionTicketing.for(production).tap { |s| s.production_ticketing_products.create!(ticket_product: bottle, position: 0) } }
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: 2.hours.from_now)) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }

  # The link as door_controller.js makes it.
  def pay_params(code: "K7Q4AB", quantities: { general.id => 2 }, products: {}, donation: "", key_listing: listing)
    pairs = ->(counts) { counts.map { |id, count| "#{id}.#{count}" }.join("-") }
    fields = { r: code, q: pairs.call(quantities), p: pairs.call(products), d: donation.to_s }
    fields.merge(s: DoorPay.signature(key_listing, fields))
  end

  it "starts the buyer's checkout at the door, with the phone's code as the order's code" do
    setup.update!(products_at_door: true)
    get door_pay_path(listing, **pay_params(products: { bottle.id => 1 }))

    order = listing.ticket_orders.sole
    expect(response).to redirect_to(tickets_checkout_path(token: order.token))
    expect(order).to have_attributes(code: "K7Q4AB", channel: "door_card", status: "pending")
    expect(order.tickets.count).to eq(2)
    expect(order.ticket_order_items.sole).to have_attributes(ticket_product_id: bottle.id, quantity: 1)
  end

  it "opens the same checkout when scanned again, and their tickets once paid, with Paid and the code to show" do
    params = pay_params
    get door_pay_path(listing, **params)
    order = listing.ticket_orders.sole

    get door_pay_path(listing, **params)
    expect(response).to redirect_to(tickets_checkout_path(token: order.token))
    expect(listing.ticket_orders.count).to eq(1)

    TicketOrderSettlement.settle!(order)
    expect(order.reload.tickets.pluck(:status).uniq).to eq([ "checked_in" ])
    get door_pay_path(listing, **params)
    expect(response).to redirect_to(tickets_order_path(token: order.token))

    follow_redirect!
    box = Nokogiri::HTML(response.body).at_css(".border-green-300")
    expect(box.text.squish).to include("Paid", "Show this to the box office.", "K7Q4AB")
  end

  it "starts again with the same code after a try that ran out of time" do
    params = pay_params
    get door_pay_path(listing, **params)
    old = listing.ticket_orders.sole
    old.update!(status: "expired", expires_at: 1.minute.ago)

    get door_pay_path(listing, **params)

    fresh = listing.ticket_orders.find_by!(code: "K7Q4AB")
    expect(fresh).not_to eq(old)
    expect(old.reload.code).not_to eq("K7Q4AB")
    expect(response).to redirect_to(tickets_checkout_path(token: fresh.token))
  end

  it "refuses a link that was changed, or signed for another date, and charges nothing" do
    params = pay_params.merge(q: "#{general.id}.9")
    get door_pay_path(listing, **params)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("This code wasn&#39;t made by CocoScout")

    other = create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: 3.hours.from_now))
    get door_pay_path(listing, **pay_params(key_listing: other))
    expect(response).to have_http_status(:unprocessable_content)
    expect(TicketOrder.count).to eq(0)
  end

  it "refuses a code another order already has, and a night that's over" do
    TicketDoor.new(listing, nil).sell({ general.id.to_s => "1" }, kind: "comp").update!(code: "K7Q4AB")
    get door_pay_path(listing, **pay_params)
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("This code has already been used")

    travel 3.days do
      get door_pay_path(listing, **pay_params(code: "ZZZZZ2"))
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("This code is for a night that")
    end
  end
end
