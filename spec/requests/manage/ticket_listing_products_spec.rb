# frozen_string_literal: true

require "rails_helper"

# A show's Products card: each product opens to who bought it, and "Add a
# product" records one paid outside CocoScout (Tim, 2026-12-08: the bottle
# bought with Ticket Tailor tickets was forgotten at show time), for a buyer
# from another site or on one of the show's orders, onto the door's To
# deliver list and into the show's financials.
RSpec.describe "Products on a show's page", type: :request do
  let(:password) { "Password123!" }
  let(:manager) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: manager) }
  let(:production) { create(:production, organization: org, name: "Rising Stars") }
  let(:show) { create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 19, min: 30)) }
  let(:bottle) { create(:ticket_product, organization: org, name: "Champagne bottle", price_cents: 4_500) }
  let!(:setup) do
    TicketingProfile.for(org).update!(enabled: true)
    ProductionTicketing.for(production).tap { |s| s.production_ticketing_products.create!(ticket_product: bottle, position: 0) }
  end
  let!(:listing) { create(:ticket_listing, organization: org, show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60) }

  # Avery bought two tickets and a bottle here.
  let!(:avery) do
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
    TicketCheckout.set_items!(order, { bottle.id.to_s => "1" })
    order.update!(buyer_name: "Avery Buyer", buyer_email: "avery@example.com")
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_1", charge_id: "ch_1")
    order.reload
  end

  before do
    create(:organization_role, :manager, user: manager, organization: org)
    post handle_signin_path, params: { email_address: manager.email_address, password: password }
    get manage_path
  end

  def card
    Nokogiri::HTML(response.body).at_css("#products")
  end

  it "opens each product to who bought it, with a way to their order" do
    get manage_ticket_listing_path(listing)
    expect(card.text.squish).to include("Add a product", "Champagne bottle", "Avery Buyer", avery.code, "Not delivered yet")
    expect(card.at_css("details summary")).to be_present
    expect(card.css("a").map { |a| a["href"] }).to include(manage_ticket_order_path(avery.id))
    expect(response.body).to include('id="add-product-modal"')
    # A bottle bought with its order can't be removed from here.
    expect(card.text).not_to include("Remove")
  end

  it "adds a bottle for someone who bought on Ticket Tailor: an order holding just the bottle, at the door, in the financials" do
    expect {
      post manage_ticket_listing_products_path(listing), params: { for: "elsewhere", buyer_name: "Lee Park", source_id: "new", new_source_name: "Ticket Tailor",
                                                                   product_id: bottle.id, quantity: "1", amount: "45" }
    }.to change(TicketOrder, :count).by(1)
    expect(flash[:notice]).to eq("1 × Champagne bottle added for Lee Park. It's on the door's To deliver list.")

    order = TicketOrder.last
    item = order.ticket_order_items.sole
    expect([ order.channel, order.money_path, order.status, order.total_cents, order.buyer_name ]).to eq([ "elsewhere", "external", "paid", 0, "Lee Park" ])
    expect([ item.paid_on, item.ticket_source.name, item.unit_price_cents, item.status, item.added_by ]).to eq([ "elsewhere", "Ticket Tailor", 4_500, "valid", manager ])

    # On the guest list, the Products card, and the door.
    get manage_ticket_listing_path(listing)
    guests = Nokogiri::HTML(response.body).at_css("#guests").text.squish
    expect(guests).to include("Lee Park", "Tickets on Ticket Tailor", "1 × Champagne bottle")
    # Each row has its products under its tickets, and the last column is
    # never empty: check-in for tickets, delivery for someone holding only a product.
    rows = Nokogiri::HTML(response.body).css("#guests li").to_h { |row| [ row.at_css("a").text.squish, row ] }
    expect(rows["Lee Park"].at_css("[data-guest-holds]").css("> div").map { |line| line.text.squish }).to eq([ "Tickets on Ticket Tailor", "1 × Champagne bottle" ])
    expect(rows["Lee Park"].at_css("[data-guest-state]").text.squish).to eq("Not delivered yet")
    expect(rows["Avery Buyer"].at_css("[data-guest-holds]").css("> div").map { |line| line.text.squish }).to eq([ "2 × General", "1 × Champagne bottle" ])
    expect(rows["Avery Buyer"].at_css("[data-guest-state]").text.squish).to eq("Not checked in yet")
    expect(card.text.squish).to include("Lee Park", "Ticket Tailor", "Remove")
    expect(Ticketing::ListingStats.of(listing).products_sold).to eq(2)
    expect(listing.ticket_order_items.sold.reject(&:fulfilled?).sum(&:quantity)).to eq(2)

    # Ticket Tailor's money, as the site's own other-revenue line; CocoScout's stays Avery's.
    details = show.reload.show_financials.normalized_other_revenue_details
    expect(details).to contain_exactly({ "description" => "CocoScout products", "amount" => 45.0 }, { "description" => "Ticket Tailor products", "amount" => 45.0 })
    expect(TicketOutsideSales.fed_source_ids(show)).to include(item.ticket_source_id)

    # Removed: void, the order with it, and out of the financials.
    delete manage_ticket_listing_product_path(listing, item_id: item.id)
    expect([ item.reload.status, order.reload.status ]).to eq([ "void", "canceled" ])
    expect(show.reload.show_financials.normalized_other_revenue_details).to eq([ { "description" => "CocoScout products", "amount" => 45.0 } ])
  end

  it "uses the sites already named, and a product that counts as ticket revenue joins the site's line" do
    site = org.ticket_sources.create!(name: "Ticket Tailor")
    bottle.update!(counts_toward_ticket_revenue: true)
    get manage_ticket_listing_path(listing)
    expect(Nokogiri::HTML(response.body).css("#add-product-modal select[name=source_id]").first.css("option").map(&:text)).to eq([ "Ticket Tailor", "Another site…" ])

    post manage_ticket_listing_products_path(listing), params: { for: "elsewhere", buyer_name: "Lee Park", source_id: site.id, product_id: bottle.id, quantity: "2", amount: "80" }
    item = TicketOrderItem.last
    expect([ item.ticket_source, item.quantity, item.price_cents ]).to eq([ site, 2, 8_000 ])
    line = show.reload.show_financials.ticket_sales_lines.find_by(ticket_source: site)
    expect([ line.tickets_sold, line.amount.to_f ]).to eq([ 0, 80.0 ])
  end

  it "adds a bottle paid in cash at the door to an order here, outside its card total and its refunds" do
    total = avery.total_cents
    post manage_ticket_listing_products_path(listing), params: { for: "order", order_id: avery.id, paid_on: "cash", product_id: bottle.id, quantity: "1", amount: "" }
    added = avery.ticket_order_items.find_by(paid_on: "cash")
    expect([ added.quantity, added.unit_price_cents, added.status ]).to eq([ 1, 4_500, "valid" ])
    expect(avery.reload.total_cents).to eq(total)
    expect(TicketOrderRefund.refundable_items(avery)).not_to include(added)
    expect(TicketCheckout.order_items(avery).size).to eq(3)
    expect(show.reload.show_financials.normalized_other_revenue_details).to eq([ { "description" => "CocoScout products", "amount" => 90.0 } ])

    get manage_ticket_order_path(avery.id)
    expect(response.body).to include("Cash at the door")
  end

  it "says what's missing instead of adding" do
    post manage_ticket_listing_products_path(listing), params: { for: "elsewhere", buyer_name: " ", source_id: "new", new_source_name: "Ticket Tailor", product_id: bottle.id, quantity: "1" }
    expect(flash[:alert]).to eq("Enter the buyer's name.")
    post manage_ticket_listing_products_path(listing), params: { for: "elsewhere", buyer_name: "Lee", source_id: "new", new_source_name: "", product_id: bottle.id, quantity: "1" }
    expect(flash[:alert]).to eq("Choose the site they bought it on.")
    post manage_ticket_listing_products_path(listing), params: { for: "order", order_id: "", paid_on: "cash", product_id: bottle.id, quantity: "1" }
    expect(flash[:alert]).to eq("Choose whose order it goes on.")
    expect(TicketOrderItem.where.not(paid_on: nil)).to be_empty
  end
end
