# frozen_string_literal: true

require "rails_helper"

# A season (Tim, 2026-12-09, the redrawn season pages): a grid of
# productions by series with a price for each zone; subscribers who keep
# their seats in a series, and subscribers who choose a date and seats for
# each production; and the renewal board, where a request for other seats is
# answered.
RSpec.describe "Ticket seasons", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview") } }
  let!(:location) { create(:location, organization: org, name: "Main Stage") }
  let(:room) { location.default_room }
  let!(:chart) do
    chart = org.seat_charts.create!(location_space: room, name: "Main Stage")
    orchestra = chart.sections.create!(name: "Orchestra", kind: "rows", position: 0)
    orchestra.add_rows!(count: 2, per_row: 6, first_row: "A", first_number: 1)
    chart.relayout!
    chart.update!(status: "active")
    chart
  end
  let(:orchestra) { chart.sections.first }

  # A production with two nights (a Friday and a Saturday), Premium in row A
  # and Standard in row B.
  def production_with_dates(name, first_day)
    production = create(:production, organization: org, name: name)
    setup = ProductionTicketing.create!(production: production, organization: org, enabled: true)
    premium = setup.ticket_tiers.create!(name: "Premium", price_cents: 4_000, position: 0)
    standard = setup.ticket_tiers.create!(name: "Standard", price_cents: 2_500, position: 1)
    premium.zones.create!(seat_section: orchestra, row_labels: %w[A])
    standard.zones.create!(seat_section: orchestra, row_labels: %w[B])
    setup.update!(seating_mode: "reserved", seat_chart: chart)
    shows = [ 0, 1 ].map { |offset| create(:show, production: production, location: location, date_and_time: (first_day + offset.days).change(hour: 19)) }
    ProductionTicketingDates.sync!(setup)
    [ production, shows.map { |show| TicketListing.find_by!(show: show) } ]
  end

  let!(:tale) { production_with_dates("The Winter's Tale", 20.days.from_now) }
  let!(:town) { production_with_dates("Our Town", 50.days.from_now) }

  def seat(label) = orchestra.seats.find_by!(label: label)

  # A season with a Friday and a Saturday series, priced by zone, on sale.
  def build_season(name: "2027 Season", productions: [ tale, town ], sold_as: %w[series])
    post manage_ticket_seasons_path, params: { name: name }
    pass = org.ticket_passes.find_by!(name: name)
    productions.each { |production, _| post manage_ticket_season_productions_path(pass), params: { production_id: production.id } }
    %w[Friday Saturday].each { |series| post manage_ticket_season_series_index_path(pass), params: { name: series } }
    pass.series.each_with_index do |series, index|
      productions.each { |production, listings| patch manage_ticket_season_cell_path(pass), params: { series_id: series.id, production_id: production.id, listing_id: listings[index].id } }
    end
    patch manage_ticket_season_path(pass), params: { zone_prices: { "Premium" => "70", "Standard" => "40.00" } }
    patch manage_ticket_season_path(pass), params: { sold_as: sold_as }
    patch manage_ticket_season_path(pass), params: { status: "on_sale" }
    pass.reload
  end

  def pay!(order, name:, email:)
    order.ticket_purchase.ticket_orders.each { |o| o.update!(buyer_name: name, buyer_email: email) }
    TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_#{SecureRandom.hex(3)}")
  end

  before do
    intent = double("intent", id: "pi_season", client_secret: "secret", status: "succeeded", latest_charge: nil)
    allow(Stripe::PaymentIntent).to receive(:create).and_return(intent)
    allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(intent)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  it "builds the grid, prices it by zone, and sells a series with each seat at its zone's price" do
    post manage_ticket_seasons_path, params: { name: "2027 Season" }
    pass = org.ticket_passes.find_by!(name: "2027 Season")
    expect(pass).to have_attributes(kind: "subscription", status: "draft")
    expect(response).to redirect_to(manage_ticket_pass_path(pass))

    [ tale, town ].each { |production, _| post manage_ticket_season_productions_path(pass), params: { production_id: production.id } }
    post manage_ticket_season_series_index_path(pass), params: { name: "Friday" }
    post manage_ticket_season_series_index_path(pass), params: { name: "Saturday" }
    friday, saturday = pass.series.to_a
    patch manage_ticket_season_cell_path(pass), params: { series_id: friday.id, production_id: tale.first.id, listing_id: tale.last[0].id }
    patch manage_ticket_season_cell_path(pass), params: { series_id: friday.id, production_id: town.first.id, listing_id: town.last[0].id }
    patch manage_ticket_season_cell_path(pass), params: { series_id: saturday.id, production_id: tale.first.id, listing_id: tale.last[1].id }
    # A date belongs to one series.
    patch manage_ticket_season_cell_path(pass), params: { series_id: saturday.id, production_id: town.first.id, listing_id: town.last[0].id }
    expect(flash[:alert]).to eq("Another series already has that date.")

    # With a cell still empty and no prices, it can't go on sale.
    get manage_ticket_pass_path(pass)
    expect(response.body).to include("What it covers", "The Winter&#39;s Tale", "Our Town", "Friday", "Saturday", "Choose a date", "Price for the season", "Premium", "Standard",
                                     "Before this season can go on sale", "Choose a date for every show in every series")
    patch manage_ticket_season_path(pass), params: { status: "on_sale" }
    expect(flash[:alert]).to include("Choose a date for every show in every series")
    expect(pass.reload.status).to eq("draft")

    patch manage_ticket_season_cell_path(pass), params: { series_id: saturday.id, production_id: town.first.id, listing_id: town.last[1].id }
    patch manage_ticket_season_path(pass), params: { zone_prices: { "Premium" => "70", "Standard" => "40.00" } }
    expect(pass.reload.zone_prices).to eq("Premium" => 7_000, "Standard" => 4_000)
    get manage_ticket_pass_path(pass)
    expect(response.body).to include("Everything is in place", "Put on sale")
    patch manage_ticket_season_path(pass), params: { status: "on_sale" }
    expect(pass.reload.status).to eq("on_sale")

    # The buyer's page: a series at a time, each zone at its season price.
    get tickets_pass_path(org: "lakeview", pass: pass.slug, series: saturday.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("A season subscription: 2 shows", "Friday", "Saturday", "Pick your seats", "data-seat-map-payload-value", "White seats are free on every date of Saturday")
    expect(response.body).not_to include("choose your own dates")

    # One Premium seat and one Standard seat, on both Saturdays.
    post tickets_pass_checkout_path(org: "lakeview", pass: pass.slug), params: { series_id: saturday.id, seat_ids: [ seat("A 3").id, seat("B 3").id ] }
    expect(response).to redirect_to(%r{/tickets/checkout/})
    order = TicketOrder.order(:id).last
    purchase = order.ticket_purchase
    expect(purchase.ticket_orders.map(&:ticket_listing_id)).to match_array([ tale.last[1].id, town.last[1].id ])
    tickets = purchase.ticket_orders.flat_map(&:tickets)
    expect(tickets.map { |t| [ t.seat.label, t.ticket_tier.name, t.price_cents - t.discount_cents ] }).to match_array(
      [ [ "A 3", "Premium", 3_500 ], [ "A 3", "Premium", 3_500 ], [ "B 3", "Standard", 2_000 ], [ "B 3", "Standard", 2_000 ] ]
    )
    subscription = purchase.ticket_subscriptions.sole
    expect(subscription).to have_attributes(series: saturday, zone_name: "Premium and Standard", quantity: 2)

    # The Friday series still has those seats; Saturday does not.
    expect(Ticketing::Subscriptions.open_seats(pass, friday.rows).keys).to include(seat("A 3").id)
    expect(Ticketing::Subscriptions.open_seats(pass, saturday.rows).keys).not_to include(seat("A 3").id, seat("B 3").id)
    # A season with several series needs one named.
    post tickets_pass_checkout_path(org: "lakeview", pass: pass.slug), params: { seat_ids: [ seat("A 1").id ] }
    expect(flash[:alert]).to eq("Choose a series.")

    perform_enqueued_jobs { pay!(order, name: "Dana Whitfield", email: "dana@example.com") }
    expect(subscription.reload.status).to eq("active")
    get manage_ticket_pass_path(pass)
    expect(response.body).to include("Dana Whitfield", "Saturday · A 3 and B 3", "1 · 2", "$110.00", "0 renewed, 1 new", "Take off sale")
    # Subscribers hold seats there, so the date and the series stay.
    patch manage_ticket_season_cell_path(pass), params: { series_id: saturday.id, production_id: tale.first.id, listing_id: "" }
    expect(flash[:alert]).to include("Subscribers hold seats on that date")
    delete manage_ticket_season_series_path(pass, saturday)
    expect(flash[:alert]).to eq("Saturday has subscribers, so it stays.")

    # The old list is the sub page now.
    get manage_ticket_passes_path
    expect(response).to redirect_to(manage_ticket_programs_path)
    follow_redirect!
    expect(response.body).to include("Seasons, memberships, and groups", "New season", "2027 Season", "1 subscriber")
    expect(BooksReconciliation.check(org)).to be_empty
  end

  it "sells a subscription whose buyers choose a date and their seats for each production" do
    pass = build_season(sold_as: %w[series choose])
    expect(pass).to have_attributes(status: "on_sale", subscriber_dates: "both")

    get tickets_pass_path(org: "lakeview", pass: pass.slug)
    expect(response.body).to include("Or choose your own dates", "per seat for the season", "$40.00", "$70.00")

    post tickets_pass_checkout_path(org: "lakeview", pass: pass.slug), params: { choose: 1, zone: "Standard", quantity: 2 }
    purchase = TicketPurchase.order(:id).last
    expect(response).to redirect_to(tickets_pass_purchase_path(token: purchase.token))
    holding = purchase.ticket_pass_holdings.sole
    expect(holding).to have_attributes(credits: 4, credit_value_cents: 2_000, price_cents: 8_000)
    subscription = purchase.ticket_subscriptions.sole
    expect(subscription).to have_attributes(status: "pending", zone_name: "Standard", quantity: 2, ticket_pass_holding: holding)
    get tickets_pass_purchase_path(token: purchase.token)
    expect(response.body).to include("2027 Season: 2 seats in Standard", "You pick each date and your seats after you pay")

    holding.update!(holder_name: "Marcus Okafor", holder_email: "marcus@example.com")
    perform_enqueued_jobs { TicketPurchaseSettlement.settle!(purchase, payment_intent_id: "pi_choice") }
    expect(subscription.reload).to have_attributes(status: "active", buyer_name: "Marcus Okafor", buyer_email: "marcus@example.com")
    welcome = ActionMailer::Base.deliveries.find { |m| m.subject == "You're subscribed: 2027 Season" }
    expect(welcome.to).to eq([ "marcus@example.com" ])
    expect(welcome.html_part.body.to_s).to include("2 seats in Standard", "each of 2 shows", tickets_subscription_path(token: subscription.token))
    # Their credits are used from the subscription's page, never the pass page.
    get tickets_pass_holding_path(token: holding.token)
    expect(response).to redirect_to(tickets_subscription_path(token: subscription.token))

    get tickets_subscription_path(token: subscription.token)
    expect(response.body).to include("2 seats in Standard", "Your shows", "The Winter&#39;s Tale", "Our Town", tickets_subscription_choose_path(token: subscription.token, listing_id: tale.last[0].id))

    get tickets_subscription_choose_path(token: subscription.token, listing_id: tale.last[1].id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Pick your 2 seats", "data-seat-map-payload-value", "Take these seats")
    # Their zone only: a Premium seat is refused.
    post tickets_subscription_choose_path(token: subscription.token, listing_id: tale.last[1].id), params: { seat_ids: [ seat("A 1").id, seat("B 1").id ] }
    expect(flash[:alert]).to eq("One of those seats was just taken. Pick again.")
    post tickets_subscription_choose_path(token: subscription.token, listing_id: tale.last[1].id), params: { seat_ids: [ seat("B 1").id, seat("B 2").id ] }
    expect(response).to redirect_to(tickets_subscription_path(token: subscription.token))
    order = TicketOrder.order(:id).last
    expect(order).to have_attributes(channel: "pass", status: "paid", ticket_listing_id: tale.last[1].id, buyer_email: "marcus@example.com")
    expect(order.tickets.map { |t| [ t.seat.label, t.ticket_tier.name ] }).to match_array([ [ "B 1", "Standard" ], [ "B 2", "Standard" ] ])
    # One date for each production.
    post tickets_subscription_choose_path(token: subscription.token, listing_id: tale.last[0].id), params: { seat_ids: [ seat("B 1").id, seat("B 2").id ] }
    expect(flash[:alert]).to include("already has its date for The Winter's Tale")
    expect(holding.reload.credits_left).to eq(2)

    get tickets_subscription_path(token: subscription.token)
    expect(response.body).to include("B 1, B 2")
    get manage_ticket_pass_path(pass)
    expect(response.body).to include("Marcus Okafor", "Chooses their dates · 2 seats in Standard", "1 subscriber with 2 seats chooses their own dates")
    expect(BooksReconciliation.check(org)).to be_empty
  end

  it "works a renewal from one board: invited, a request for other seats answered, a reminder previewed, and seats let go" do
    old = build_season(name: "2026 Season")
    saturday = old.series.find_by!(name: "Saturday")
    order = TicketCheckout.start_pass!(pass: old, series: saturday, quantity: 2, seats: [ seat("B 3").id, seat("B 4").id ])
    pay!(order, name: "Dana Whitfield", email: "dana@example.com")
    other = TicketCheckout.start_pass!(pass: old, series: saturday, quantity: 1, seats: [ seat("A 1").id ])
    pay!(other, name: "Priya Natarajan", email: "priya@example.com")
    dana = old.subscriptions.find_by!(buyer_email: "dana@example.com")
    priya = old.subscriptions.find_by!(buyer_email: "priya@example.com")

    # Next season: two new productions on the same chart, the same two series.
    doubt = production_with_dates("Doubt", 120.days.from_now)
    carol = production_with_dates("A Christmas Carol", 150.days.from_now)
    post manage_ticket_seasons_path, params: { name: "2027 Season" }
    pass = org.ticket_passes.find_by!(name: "2027 Season")
    patch manage_ticket_season_path(pass), params: { renews_from_id: old.id }
    [ doubt, carol ].each { |production, _| post manage_ticket_season_productions_path(pass), params: { production_id: production.id } }
    %w[Friday Saturday].each { |name| post manage_ticket_season_series_index_path(pass), params: { name: name } }
    pass.series.each_with_index do |series, index|
      [ doubt, carol ].each { |production, listings| patch manage_ticket_season_cell_path(pass), params: { series_id: series.id, production_id: production.id, listing_id: listings[index].id } }
    end
    # Renewal opens before the public sale: the season stays a draft, and
    # an unfinished one can't open renewal at all.
    post manage_ticket_pass_renewal_path(pass), params: { closes_at: 30.days.from_now.strftime("%Y-%m-%dT%H:%M") }
    expect(flash[:alert]).to eq("Finish this season before opening renewal. Give at least one zone a price for the season.")
    patch manage_ticket_season_path(pass), params: { zone_prices: { "Premium" => "75", "Standard" => "45" } }
    expect(pass.reload).to have_attributes(status: "draft", renews_from: old)
    new_friday, new_saturday = pass.series.to_a

    get manage_ticket_pass_renewal_board_path(pass)
    expect(response.body).to include("Open renewal from 2026 Season", "2 subscribers to invite")
    closes = 30.days.from_now.change(hour: 12)
    perform_enqueued_jobs { post manage_ticket_pass_renewal_path(pass), params: { closes_at: closes.strftime("%Y-%m-%dT%H:%M") } }
    expect(flash[:notice]).to include("2 subscribers invited")
    expect(dana.reload).to have_attributes(status: "renewal_open", renewal_pass: pass, renewal_series: new_saturday)
    expect(dana.seat_holds.map(&:ticket_listing_id)).to match_array([ doubt.last[1].id, carol.last[1].id ])

    # Dana requests other seats; the owner is notified, and the board shows it.
    get tickets_subscription_path(token: dana.token)
    expect(response.body).to include("Renew my seats", "Request different seats", "(Saturday)")
    post tickets_subscription_request_seats_path(token: dana.token), params: { note: "Closer to the aisle, on Fridays if you can." }
    expect(dana.reload).to be_seat_request_open
    notice = owner.notifications.find_by!(kind: "ticket_subscription_seat_request")
    expect(notice.title).to eq("Dana Whitfield requested other seats for 2027 Season")
    get tickets_subscription_path(token: dana.token)
    expect(response.body).to include("You requested:", "Closer to the aisle")

    get manage_ticket_pass_renewal_board_path(pass)
    expect(response.body).to include("Renewal closes on", "Invited, not yet", "Requested other seats", "for you to answer", "Dana Whitfield", "Closer to the aisle", "Find seats",
                                     "Remind the 2", "Not renewing", "Priya Natarajan")
    get manage_ticket_pass_renewal_board_path(pass, show: "requested")
    expect(response.body).to include("Dana Whitfield")
    expect(response.body).not_to include("Priya Natarajan")

    # Find seats: Friday's map, then B 1 and B 2 on the Friday series.
    get manage_ticket_pass_renewal_seats_path(pass, dana.token, series_id: new_friday.id)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Find seats for Dana Whitfield", "Hold these seats", "Closer to the aisle")
    perform_enqueued_jobs { post manage_ticket_pass_renewal_seats_path(pass, dana.token), params: { series_id: new_friday.id, seat_ids: [ seat("B 1").id, seat("B 2").id ] } }
    expect(flash[:notice]).to include("Dana Whitfield now holds B 1 and B 2 in Friday")
    expect(dana.reload).to have_attributes(renewal_series: new_friday, seat_ids: [ seat("B 1").id, seat("B 2").id ])
    expect(dana).not_to be_seat_request_open
    live = dana.seat_holds.select(&:live?)
    expect(live.map(&:ticket_listing_id)).to match_array([ doubt.last[0].id, carol.last[0].id ])
    expect(Ticketing::Subscriptions.open_seats(pass, new_saturday.rows).keys).to include(seat("B 3").id, seat("B 4").id)
    expect(Ticketing::Subscriptions.open_seats(pass, new_friday.rows).keys).not_to include(seat("B 1").id)
    changed = ActionMailer::Base.deliveries.find { |m| m.subject == "Your seats for 2027 Season" }
    expect(changed.html_part.body.to_s).to include("B 1 and B 2", "(Friday)")
    expect(owner.notifications.where(kind: "ticket_subscription_seat_request")).to be_empty

    # A reminder is previewed, then sent to both.
    get manage_ticket_pass_renewal_remind_path(pass)
    expect(response.body).to include("Who gets it", "dana@example.com", "priya@example.com", "The email", "Send to 2 subscribers")
    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs { post manage_ticket_pass_renewal_remind_path(pass) }
    expect(flash[:notice]).to eq("Reminder sent to 2 subscribers.")
    expect(ActionMailer::Base.deliveries.map(&:to).flatten).to match_array(%w[dana@example.com priya@example.com])

    # The close moves, and the held seats with it.
    later = closes + 5.days
    patch manage_ticket_pass_renewal_board_path(pass), params: { closes_at: later.strftime("%Y-%m-%dT%H:%M") }
    expect(pass.reload.renewal_closes_at).to be_within(1.minute).of(later)
    expect(dana.reload.seat_holds.select(&:live?).map(&:release_at)).to all(be_within(1.minute).of(later))

    # Dana renews the Friday seats while nobody else can purchase; Priya is not renewing.
    get manage_ticket_pass_path(pass)
    expect(response.body).to include("Renewal is open to 2026 Season&#39;s subscribers. Nobody else can purchase until you put it on sale.")
    post tickets_pass_checkout_path(org: "lakeview", pass: pass.slug), params: { series_id: new_saturday.id, seat_ids: [ seat("A 5").id ] }
    expect(response).not_to redirect_to(%r{/tickets/checkout/})
    post tickets_subscription_renew_path(token: dana.token)
    renewed = TicketOrder.order(:id).last
    expect(renewed.ticket_purchase.ticket_orders.flat_map { |o| o.tickets.map { |t| t.seat.label } }.sort).to eq([ "B 1", "B 1", "B 2", "B 2" ])
    pay!(renewed, name: "Dana Whitfield", email: "dana@example.com")
    expect(pass.subscriptions.sole).to have_attributes(status: "active", series: new_friday, renewed_from: dana)
    post manage_ticket_pass_renewal_not_renewing_path(pass, priya.token)
    expect(priya.reload.status).to eq("released")
    expect(Ticketing::Subscriptions.open_seats(pass, new_saturday.rows).keys).to include(seat("A 1").id)

    get manage_ticket_pass_renewal_board_path(pass)
    expect(response.body).to include("Renewed", "Not renewing", "1 seat let go")
    get manage_ticket_pass_path(pass)
    expect(response.body).to include("1 renewed, 0 new")
    expect(BooksReconciliation.check(org)).to be_empty
  end
end
