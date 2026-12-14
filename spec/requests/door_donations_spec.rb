# frozen_string_literal: true

require "rails_helper"

# Donations at the door (Tim, 2026-12-08): a Donation line in Sell, with
# tickets or by itself. A tap asks the person giving the two fee buttons
# first, with the phone in their hand; "Scan to pay" opens the same checkout
# on their own phone; cash is recorded with no fees; a comp carries none.
RSpec.describe "Donations at the door", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let!(:profile) do
    TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview-rep", tap_to_pay: true, donations_enabled: true, donations_at_door: true) }
  end
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: create(:production, organization: org), date_and_time: 2.hours.from_now)) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }
  let(:seller) { create(:user, password: password) }
  let(:in_app) { { "User-Agent" => "Hotwire Native iOS; Turbo Native iOS; bridge-components: [form menu door-scanner push tap-to-pay];" } }

  before do
    org.locations.create!(name: "Playhouse", address1: "48 Lantern St", city: "Providence", state: "RI", postal_code: "02903", default: true)
    org.ticketing_access_grants.create!(user: seller, access_level: "box_office")
    allow(Stripe::Terminal::Location).to receive(:create).and_return(Stripe::Terminal::Location.construct_from(id: "tml_1"))
    post handle_signin_path, params: { email_address: seller.email_address, password: password }, headers: in_app
  end

  def succeeded(id, amount, metadata)
    allow(Stripe::PaymentIntent).to receive(:retrieve).with(id)
      .and_return(double(id: id, status: "succeeded", latest_charge: "ch_#{id}", amount: amount, metadata: metadata.transform_keys(&:to_s).transform_values(&:to_s)))
    allow(Stripe::PaymentIntent).to receive(:retrieve).with(hash_including(id: id))
      .and_return(double(latest_charge: double(balance_transaction: double(fee: 70))))
  end

  it "puts a Donation line in Sell only while donations are requested at this door" do
    get door_path(listing)
    line = Nokogiri::HTML(response.body).at_css("[data-door-donation]")
    expect(line.text.squish).to include("Donation", "None", "$10", "$20", "Another amount")
    expect(line.at_css("input[name='donation']")["value"]).to eq("0")
    expect(response.body).to include("a comp carries no donation")

    profile.update!(donations_at_door: false)
    get door_path(listing)
    expect(response.body).not_to include("data-door-donation")

    post door_sell_path(listing), params: { kind: "cash", donation: "20" }
    expect(flash[:alert]).to eq("Donations aren't requested for this show.")
    expect(org.ticket_donations).to be_empty
  end

  it "records cash with the tickets and by itself, with no fees, and refuses a donation on a comp" do
    post door_sell_path(listing), params: { quantities: { general.id.to_s => "2" }, kind: "cash", buyer_name: "Walk-up", donation: "20" }
    expect(flash[:notice]).to eq("Sold 2 at the door — collect $60.00 cash, $20.00 of it a donation.")
    order = listing.ticket_orders.sole
    expect(org.ticket_donations.sole).to have_attributes(status: "paid", channel: "door_cash", ticket_order_id: order.id, total_cents: 2_000,
                                                         platform_fee_cents: 0, processing_cents: 0, org_net_cents: 2_000, recorded_by_id: seller.id)

    post door_sell_path(listing), params: { kind: "cash", donation: "5", buyer_name: "Sam Okafor" }
    expect(flash[:notice]).to eq("Recorded a $5.00 cash donation — collect it.")
    expect(listing.ticket_orders.count).to eq(1)
    expect(org.ticket_donations.order(:id).last).to have_attributes(status: "paid", channel: "door_cash", ticket_order_id: nil, total_cents: 500, donor_name: "Sam Okafor")

    post door_sell_path(listing), params: { quantities: { general.id.to_s => "1" }, kind: "comp", donation: "20" }
    expect(flash[:alert]).to eq("A comp carries no donation. Record the donation by itself.")
    post door_sell_path(listing), params: { kind: "comp", donation: "20" }
    expect(flash[:alert]).to eq("A comp carries no donation. Take the donation by card or cash.")
    expect(org.ticket_donations.count).to eq(2)

    # A donation that can't be recorded stops the sale before any ticket is sold.
    expect { post door_sell_path(listing), params: { quantities: { general.id.to_s => "2" }, kind: "cash", donation: "2.50" } }.not_to change(Ticket, :count)
    expect(flash[:alert]).to eq("Enter a donation in whole dollars, from $1 to $10,000.")
  end

  it "shows a code for tickets with a donation, and they answer the fee question on their own phone" do
    post door_sell_path(listing), params: { quantities: { general.id.to_s => "1" }, kind: "card", donation: "20" }
    order = listing.ticket_orders.sole
    donation = org.ticket_donations.sole
    expect(donation).to have_attributes(status: "pending", channel: "door_card", amount_cents: 2_000, fees_asked: true, ticket_order_id: order.id)
    expect(response).to redirect_to(door_card_path(listing, token: order.token))

    follow_redirect!
    expect(response.body).to include("1 × General, a $20.00 donation", "On their phone they choose whether to cover the fees on the donation.")
    get tickets_checkout_path(token: order.token)
    expect(Nokogiri::HTML(response.body).at_css("[data-donation-state]")["data-donation-state"]).to eq("fees")

    patch tickets_checkout_donation_path(token: order.token), params: { amount: "20", covered: true }, as: :json
    purchase = order.reload.ticket_purchase
    TicketPurchaseSettlement.settle!(purchase, payment_intent_id: "pi_door", amount_cents: purchase.card_cents)
    get door_card_status_path(listing, token: order.token)
    expect(response.parsed_body).to include("status" => "paid", "message" => "1 ticket paid by card, with a #{ActiveSupport::NumberHelper.number_to_currency(donation.reload.total_cents / 100.0)} donation, checked in.")
    expect(donation).to have_attributes(status: "paid", fees_covered: true)
  end

  it "shows a code for a donation by itself, which opens its own checkout, and cancels cleanly" do
    post door_sell_path(listing), params: { kind: "card", donation: "20" }
    donation = org.ticket_donations.sole
    purchase = donation.ticket_purchase
    expect(listing.ticket_orders).to be_empty
    expect(donation).to have_attributes(status: "pending", channel: "door_card", ticket_listing_id: listing.id, recorded_by_id: seller.id)
    expect(response).to redirect_to(door_card_path(listing, token: purchase.token))

    follow_redirect!
    expect(response.body).to include("A $20.00 donation", "<svg")
    get tickets_donation_purchase_path(token: purchase.token)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("(optional)")
    get door_card_status_path(listing, token: purchase.token)
    expect(response.parsed_body["status"]).to eq("pending")

    post door_card_cancel_path(listing, token: purchase.token)
    expect(flash[:notice]).to eq("Canceled. Nothing was charged.")
    get door_card_status_path(listing, token: purchase.token)
    expect(response.parsed_body["status"]).to eq("expired")
    expect(donation.reload.status).to eq("canceled")
  end

  it "hands the phone over for the two fee buttons before a tap, then takes the tap for a donation by itself" do
    post door_sell_path(listing), params: { kind: "tap", donation: "20" }, headers: in_app
    purchase = org.ticket_donations.sole.ticket_purchase
    expect(response).to redirect_to(door_tap_path(listing, token: purchase.token))

    follow_redirect!
    screen = Nokogiri::HTML(response.body).at_css("[data-door-tap-fees]")
    expect(screen.text.squish).to include("Hand the phone to the person giving", "A $20.00 donation to Lakeview Repertory", "Would you like to cover the fees?",
                                          "Give $20.00", "Give $22.00 and cover the fees", "Lakeview Repertory receives $20.76. Without, $18.81.")
    expect(response.body).not_to include("data-door-tap-settle-url-value")

    post door_tap_fees_path(listing, token: purchase.token), params: { covered: "1" }, headers: in_app
    expect(response).to redirect_to(door_tap_path(listing, token: purchase.token))
    donation = org.ticket_donations.sole
    expect(donation).to have_attributes(fees_asked: false, fees_covered: true, total_cents: 2_200, channel: "door_tap")

    get door_tap_path(listing, token: purchase.token), headers: in_app
    expect(response.body).to include("A $22.00 donation", "$22.00", door_tap_settle_path(listing, token: purchase.token), "Scan for a receipt")
    get tickets_donation_path(token: donation.token)
    expect(response.body).to include("This donation wasn't completed", "Nothing was charged.")
    expect(TapToPay.donation_payment_params(purchase.reload)).to include(amount_cents: 2_200, metadata: hash_including(type: "ticket_purchase", ticket_purchase_id: purchase.id.to_s),
                                                                         statement_descriptor_suffix: "LAKEVIEW RE")

    succeeded("pi_tap", 2_200, type: "ticket_purchase", ticket_purchase_id: purchase.id)
    post door_tap_settle_path(listing, token: purchase.token), params: { payment_intent_id: "pi_tap" }, as: :json, headers: in_app
    expect(response.parsed_body).to include("status" => "paid", "message" => "A $22.00 donation, paid by card.")
    expect(donation.reload).to have_attributes(status: "paid", org_net_cents: 2_076)
  end

  it "takes one tap for tickets and a donation, after the fee buttons" do
    post door_sell_path(listing), params: { kind: "tap", quantities: { general.id.to_s => "1" }, donation: "20" }, headers: in_app
    order = listing.ticket_orders.sole
    expect(response).to redirect_to(door_tap_path(listing, token: order.token))
    follow_redirect!
    expect(response.body).to include("data-door-tap-fees", "Give $20.00")

    post door_tap_fees_path(listing, token: order.token), params: { covered: "0" }, headers: in_app
    purchase = order.reload.ticket_purchase
    get door_tap_path(listing, token: order.token), headers: in_app
    expect(response.body).to include("1 × General, a $20.00 donation", ActiveSupport::NumberHelper.number_to_currency(purchase.card_cents / 100.0))
    expect(TapToPay.payment_params(order)).to include(amount_cents: purchase.card_cents, metadata: hash_including(type: "ticket_purchase", ticket_purchase_id: purchase.id.to_s,
                                                                                                                  ticket_order_id: order.id.to_s),
                                                      statement_descriptor_suffix: "LAKEVIEW RE")
    expect(purchase.card_cents).to eq(order.total_cents + 2_000)

    succeeded("pi_both", purchase.card_cents, type: "ticket_purchase", ticket_purchase_id: purchase.id, ticket_order_id: order.id)
    post door_tap_settle_path(listing, token: order.token), params: { payment_intent_id: "pi_both" }, as: :json, headers: in_app
    expect(response.parsed_body).to include("status" => "paid", "message" => "1 ticket paid by card, with a $20.00 donation, checked in.")
    expect(order.reload).to be_paid
    expect(org.ticket_donations.sole).to have_attributes(status: "paid", fees_covered: false, total_cents: 2_000)

    get tickets_order_receipt_path(token: order.token)
    expect(response.body).to include("Donation", ActiveSupport::NumberHelper.number_to_currency(purchase.card_cents / 100.0))
  end
end
