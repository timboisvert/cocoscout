# frozen_string_literal: true

require "rails_helper"

# Running ticketing with only the API (Tim, 2026-12-09): the box office, a
# place, a production, its dates and prices, moving and canceling a date
# nobody is cast or scheduled on, the sales report, and two more webhooks.
RSpec.describe "Public API: ticketing with only the API", type: :request do
  let(:org) { create(:organization, :pro, name: "The Basement") }
  let(:production) { create(:production, organization: org, name: "Late Night Sketch") }
  let(:location) { create(:location, organization: org, name: "The Basement") }
  let(:key_and_token) { api_key_for(org, access: "write") }
  let(:key) { key_and_token.first }
  let(:token) { key_and_token.last }
  let(:types) { [ { name: "General", price_cents: 2_000, quantity: 60 }, { name: "Front row", price_cents: 3_000, quantity: 8 } ] }
  let(:night) { 6.days.from_now.change(hour: 20, min: 0) }

  def selling!(target = production)
    api_post "/v1/productions/#{target.id}/ticketing", token: token, body: { ticket_types: types }, method: :put
    expect(response).to have_http_status(:ok), response.body
  end

  describe "the box office" do
    it "reads and changes its settings, and keeps the tax rule read-only" do
      api_get "/v1/box_office", token: token
      expect(json).to include("open" => false, "fees" => "buyer")
      expect(json["tax"]).to include("collected" => false)

      api_post "/v1/box_office", token: token, body: { open: true, fees: "organization", max_per_order: 6, welcome_line: "Comedy every night." }, method: :put
      expect(response).to have_http_status(:ok), response.body
      expect(json).to include("open" => true, "fees" => "organization", "max_per_order" => 6, "welcome_line" => "Comedy every night.")
      expect(json["url"]).to include("/tickets/")
      expect(TicketingProfile.for(org)).to have_attributes(enabled: true, default_fee_mode: "org")

      api_post "/v1/box_office", token: token, body: { tax: { collected: true } }, method: :put
      expect(json.dig("error", "type")).to eq("read_only")
      api_post "/v1/box_office", token: token, body: { fees: "nobody" }, method: :put
      expect(response).to have_http_status(:bad_request)
    end
  end

  describe "locations" do
    it "adds one with its rooms, then changes it" do
      api_post "/v1/locations", token: token, body: { name: "The Annex", address1: "12 Side St", city: "Chicago", state: "IL", postal_code: "60622",
                                                      rooms: [ { name: "Upstairs", capacity: 40 }, { name: "Cellar", capacity: 25 } ] }
      expect(response).to have_http_status(:created), response.body
      expect(json["rooms"].map { |r| [ r["name"], r["capacity"] ] }).to contain_exactly([ "Upstairs", 40 ], [ "Cellar", 25 ])
      added = org.locations.find(json["id"])
      room_id = json["rooms"].find { |r| r["name"] == "Cellar" }["id"]

      api_post "/v1/locations/#{added.id}", token: token, body: { name: "The Annex Theater", rooms: [ { id: room_id, capacity: 30 }, { name: "Lobby" } ] }, method: :patch
      expect(response).to have_http_status(:ok), response.body
      expect(json["name"]).to eq("The Annex Theater")
      expect(json["rooms"].map { |r| [ r["name"], r["capacity"] ] }).to contain_exactly([ "Upstairs", 40 ], [ "Cellar", 30 ], [ "Lobby", nil ])
    end

    it "gives a location with no rooms named its one room, and never changes another organization's" do
      api_post "/v1/locations", token: token, body: { name: "The Loft", address1: "9 High St", city: "Chicago", state: "IL", postal_code: "60601" }
      expect(json["rooms"].size).to eq(1)

      theirs = create(:location, organization: create(:organization))
      api_post "/v1/locations/#{theirs.id}", token: token, body: { name: "Ours now" }, method: :patch
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "PUT /v1/productions/:id/ticketing" do
    it "starts the production selling: its dates are listed, and the box office opens" do
      show = create(:show, production: production, location: location, date_and_time: night)
      api_post "/v1/productions/#{production.id}/ticketing", token: token, body: { ticket_types: types, fees: "organization", max_per_order: 4 }, method: :put
      expect(response).to have_http_status(:ok), response.body
      expect(json).to include("selling" => true, "fees" => "organization", "fees_from" => "production", "max_per_order" => 4, "shows_on_sale" => 1)
      expect(json["ticket_types"].map { |t| t["name"] }).to eq([ "General", "Front row" ])
      expect(production.reload.tickets_mode).to eq("cocoscout")
      expect(TicketingProfile.for(org)).to be_enabled

      api_get "/v1/shows/#{show.id}", token: token
      expect(json).to include("status" => "on_sale", "fees" => "organization", "capacity" => 68)
    end

    it "changes a ticket type it knows by name, and adds one it doesn't" do
      selling!
      api_post "/v1/productions/#{production.id}/ticketing", token: token,
                                                             body: { ticket_types: [ { name: "general", price_cents: 2_200 }, { name: "Balcony", price_cents: 1_500, quantity: 20 } ] }, method: :put
      expect(json["ticket_types"].map { |t| [ t["name"], t["price_cents"], t["quantity"] ] })
        .to eq([ [ "General", 2_200, 60 ], [ "Front row", 3_000, 8 ], [ "Balcony", 1_500, 20 ] ])
    end

    it "needs ticket types the first time, and stops selling when told to" do
      api_post "/v1/productions/#{production.id}/ticketing", token: token, body: { fees: "buyer" }, method: :put
      expect(json.dig("error", "type")).to eq("missing_parameter")

      selling!
      api_post "/v1/productions/#{production.id}/ticketing", token: token, body: { selling: false }, method: :put
      expect(json).to include("selling" => false)
      api_get "/v1/productions/#{production.id}/ticketing", token: token
      expect(json).to include("selling" => false, "shows_on_sale" => 0)
    end
  end

  describe "POST /v1/shows with its production, its place, and its ticketing" do
    it "makes all of it in one call" do
      api_post "/v1/shows", token: token, body: {
        production: { name: "Improv Jam" }, starts_at: night.iso8601, duration_minutes: 90,
        location: { name: "The Annex", address1: "12 Side St", city: "Chicago", state: "IL", postal_code: "60622" },
        ticketing: { status: "on_sale", fees: "organization", ticket_types: types }
      }
      expect(response).to have_http_status(:created), response.body
      expect(json).to include("status" => "on_sale", "fees" => "organization", "capacity" => 68)
      expect(json.dig("production", "name")).to eq("Improv Jam")
      expect(json.dig("venue", "name")).to eq("The Annex")
      expect(json["ticket_types"].map { |t| t["name"] }).to eq([ "General", "Front row" ])
      expect(org.productions.find_by(name: "Improv Jam").production_ticketing).to be_enabled
      expect(TicketingProfile.for(org)).to be_enabled
    end

    it "uses the production and the location it already has by that name" do
      production
      location
      api_post "/v1/shows", token: token, body: { production: { name: "late night sketch" }, starts_at: night.iso8601, location: { name: "the basement" } }
      expect(response).to have_http_status(:created), response.body
      expect(json.dig("production", "id")).to eq(production.id)
      expect(json.dig("venue", "location_id")).to eq(location.id)
      expect(org.productions.count).to eq(1)
      expect(org.locations.count).to eq(1)
    end

    it "adds an online date" do
      api_post "/v1/shows", token: token, body: { production_id: production.id, starts_at: night.iso8601, online: true }
      expect(response).to have_http_status(:created), response.body
      expect(json).to include("online" => true, "venue" => nil)
    end

    it "gives a later date its own ticket types only when they differ from the production's" do
      create(:show, production: production, location: location, date_and_time: night)
      selling!
      api_post "/v1/shows", token: token, body: { production_id: production.id, starts_at: (night + 1.day).iso8601, ticketing: { ticket_types: types } }
      expect(response).to have_http_status(:created), response.body
      expect(Show.find(json["id"]).ticket_listing.inherits_tiers).to be(true)

      api_post "/v1/shows", token: token, body: { production_id: production.id, starts_at: (night + 2.days).iso8601, ticketing: { status: "draft", ticket_types: [ { name: "Gala", price_cents: 7_500, quantity: 30 } ] } }
      expect(response).to have_http_status(:created), response.body
      gala = Show.find(json["id"]).ticket_listing
      expect(gala).to have_attributes(inherits_tiers: false, status: "draft")
      expect(gala.ticket_tiers.select { |t| t.archived_at.nil? }.map { |t| [ t.name, t.price_cents ] }).to eq([ [ "Gala", 7_500 ] ])
    end

    it "makes nothing when the ticketing can't be set up" do
      api_post "/v1/shows", token: token, body: { production: { name: "Half Made" }, starts_at: night.iso8601, location_id: location.id, ticketing: { status: "on_sale" } }
      expect(json.dig("error", "type")).to eq("missing_parameter")
      expect(org.productions.where(name: "Half Made")).to be_empty
      expect(Show.where(production_id: org.productions.select(:id))).to be_empty
    end
  end

  describe "PUT /v1/shows/:id/ticketing" do
    it "gives one date its own fees, sales window, and order limit" do
      show = create(:show, production: production, location: location, date_and_time: night)
      selling!
      closes = (night - 2.hours).iso8601
      api_post "/v1/shows/#{show.id}/ticketing", token: token, body: { fees: "organization", sales_close_at: closes, max_per_order: 2 }, method: :put
      expect(response).to have_http_status(:ok), response.body
      expect(json).to include("fees" => "organization")
      expect(Time.zone.parse(json["sales_close_at"])).to be_within(1.second).of(night - 2.hours)
      expect(show.ticket_listing.reload).to have_attributes(fee_mode: "org", max_per_order: 2)

      api_post "/v1/shows/#{show.id}/ticketing", token: token, body: { fees: nil }, method: :put
      expect(json).to include("fees" => "buyer")
    end
  end

  describe "moving and canceling a date" do
    let!(:show) { create(:show, production: production, location: location, date_and_time: night, duration_minutes: 90) }

    it "moves a date nobody is cast or scheduled on, through the app's own change" do
      selling!
      to = night + 1.day + 1.hour
      api_post "/v1/shows/#{show.id}/move", token: token, body: { starts_at: to.iso8601 }
      expect(response).to have_http_status(:ok), response.body
      expect(json["change"]).to include("kind" => "move", "status" => "done")
      expect(Time.zone.parse(json.dig("show", "starts_at"))).to be_within(1.second).of(to)
      expect(show.reload).to have_attributes(duration_minutes: 90)
      expect(show.date_and_time).to be_within(1.second).of(to)
      expect(org.date_changes.last).to have_attributes(kind: "move", status: "applied", show_id: show.id)
    end

    it "cancels one with nobody to refund on the spot, and stops its sales" do
      selling!
      api_post "/v1/shows/#{show.id}/cancel", token: token
      expect(response).to have_http_status(:ok), response.body
      expect(json.dig("show", "status")).to eq("canceled")
      expect(json["change"]).to include("kind" => "cancel", "status" => "done", "refunding_orders" => 0)
      expect(show.reload).to be_canceled
      expect(show.ticket_listing.reload.status).to eq("canceled")

      api_post "/v1/shows/#{show.id}/cancel", token: token
      expect(json.dig("error", "type")).to eq("already_canceled")
    end

    it "refunds card buyers after the answer, and only tells a test key what it would refund" do
      selling!
      listing = show.reload.ticket_listing
      general = listing.ticket_tiers.find_by(name: "General")
      order = TicketCheckout.start!(listing: listing, quantities: { general.id => 2 })
      order.update!(buyer_name: "Jordan Lee", buyer_email: "jordan@example.com")
      TicketOrderSettlement.settle!(order)

      _key, test_token = api_key_for(org, access: "write", mode: "test")
      api_post "/v1/shows/#{show.id}/cancel", token: test_token
      expect(response).to have_http_status(:ok), response.body
      expect(json).to include("test" => true, "canceled" => false, "would_refund_orders" => 1, "would_refund_cents" => order.reload.total_cents)

      expect { api_post "/v1/shows/#{show.id}/cancel", token: token }.to have_enqueued_job(DateChangeApplyJob)
      expect(response).to have_http_status(:accepted), response.body
      expect(json["change"]).to include("kind" => "cancel", "status" => "working", "refunding_orders" => 1, "refunding_cents" => order.total_cents)
      expect(org.date_changes.last).to have_attributes(kind: "cancel", status: "applying")
      expect(show.reload).not_to be_canceled
    end

    it "emails the buyers of a date that moved, unless told not to" do
      selling!
      listing = show.reload.ticket_listing
      general = listing.ticket_tiers.find_by(name: "General")
      order = TicketCheckout.start!(listing: listing, quantities: { general.id => 1 })
      order.update!(buyer_name: "Jordan Lee", buyer_email: "jordan@example.com")
      TicketOrderSettlement.settle!(order)

      api_post "/v1/shows/#{show.id}/move", token: token, body: { starts_at: (night + 2.days).iso8601, email_buyers: false }
      expect(response).to have_http_status(:ok), response.body
      expect(TicketShowChange.orders(listing).count).to eq(1)

      api_post "/v1/shows/#{show.id}/move", token: token, body: { starts_at: (night + 3.days).iso8601 }
      expect(response).to have_http_status(:ok), response.body
      expect(json.dig("change", "done").join(" ")).to include("1 buyer emailed")
      expect(TicketShowChange.orders(listing).count).to eq(0)

      api_post "/v1/shows/#{show.id}/move", token: token, body: { starts_at: (night + 3.days).iso8601 }
      expect(json.dig("error", "type")).to eq("nothing_to_change")
      api_post "/v1/shows/#{show.id}/move", token: token, body: { duration_minutes: 120 }
      expect(response).to have_http_status(:ok), response.body
      expect(show.reload.duration_minutes).to eq(120)
    end

    it "adds a tool's note to the buyers' email, after the line that says what changed" do
      selling!
      listing = show.reload.ticket_listing
      general = listing.ticket_tiers.find_by(name: "General")
      order = TicketCheckout.start!(listing: listing, quantities: { general.id => 1 })
      order.update!(buyer_name: "Jordan Lee", buyer_email: "jordan@example.com")
      TicketOrderSettlement.settle!(order)
      ActionMailer::Base.deliveries.clear

      api_post "/v1/shows/#{show.id}/move", token: token, body: { starts_at: (night + 2.days).iso8601, note_to_buyers: "x" * 501 }
      expect(response).to have_http_status(:bad_request)
      expect(json.dig("error", "type")).to eq("bad_parameter")
      expect(show.reload.date_and_time).to be_within(1.second).of(night)

      perform_enqueued_jobs do
        api_post "/v1/shows/#{show.id}/move", token: token, body: { starts_at: (night + 2.days).iso8601, note_to_buyers: "The band's flight was {{first_name}} canceled.\n\nSorry!" }
      end
      expect(response).to have_http_status(:ok), response.body
      mail = ActionMailer::Base.deliveries.find { |m| m.to == [ "jordan@example.com" ] }
      text = Nokogiri::HTML(mail.html_part&.body&.to_s || mail.body.to_s).text.squish
      expect(text).to match(/has a new date\.\s*The band's flight was first_name canceled\. Sorry!\s*Your tickets were for/)
      expect(text).to include("Hi Jordan")

      api_post "/v1/shows/#{show.id}/cancel", token: token, body: { note_to_buyers: "The building lost power." }
      expect(response).to have_http_status(:accepted), response.body
      body = org.date_changes.last.choice(:buyers_body)
      expect(body).to include("is canceled.\n\nThe building lost power.\n\n{{what_happens}}")
    end

    it "leaves a date with cast for CocoScout, where they're notified" do
      role = create(:role, production: production)
      person = create(:person)
      ShowPersonRoleAssignment.create!(show: show, role: role, assignable: person)
      api_post "/v1/shows/#{show.id}/cancel", token: token
      expect(response).to have_http_status(:unprocessable_content)
      expect(json.dig("error", "type")).to eq("change_in_cocoscout")
      expect(json.dig("error", "message")).to include("cast")
      api_post "/v1/shows/#{show.id}/move", token: token, body: { starts_at: (night + 1.day).iso8601 }
      expect(json.dig("error", "type")).to eq("change_in_cocoscout")
      expect(show.reload).to have_attributes(canceled: false)
      expect(show.date_and_time).to be_within(1.second).of(night)
    end

    it "keeps a test key's move to the answer" do
      _key, test_token = api_key_for(org, access: "write", mode: "test")
      api_post "/v1/shows/#{show.id}/move", token: test_token, body: { starts_at: (night + 1.day).iso8601 }
      expect(response).to have_http_status(:ok), response.body
      expect(json["change"]).to include("status" => "done")
      expect(show.reload.date_and_time).to be_within(1.second).of(night)
      expect(org.date_changes).to be_empty
    end

    it "never touches another organization's date" do
      theirs = create(:show, production: create(:production, organization: create(:organization)), date_and_time: night)
      api_post "/v1/shows/#{theirs.id}/cancel", token: token
      expect(response).to have_http_status(:not_found)
      expect(theirs.reload).not_to be_canceled
    end
  end

  describe "checkouts" do
    let!(:show) { create(:show, production: production, location: location, date_and_time: night) }
    let(:general) { show.reload.ticket_listing.ticket_tiers.find_by(name: "General") }

    before { selling! }

    it "records the channel as api, and reads back by id" do
      api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 2 } ] }
      expect(response).to have_http_status(:created), response.body
      expect(json).to include("status" => "holding", "channel" => "api")
      expect(json["checkout_url"]).to include("/tickets/checkout/#{json['checkout_token']}")
      api_get "/v1/checkouts/#{json['id']}", token: token
      expect(json).to include("status" => "holding", "channel" => "api")
    end

    it "refuses while the box office is closed" do
      TicketingProfile.for(org).update!(enabled: false)
      api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 1 } ] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(json.dig("error", "type")).to eq("box_office_closed")
    end

    it "holds no more than 50 tickets for one key at once" do
      TicketingProfile.for(org).update!(default_max_per_order: 100)
      api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 45 } ] }
      expect(response).to have_http_status(:created), response.body
      api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 6 } ] }
      expect(response).to have_http_status(:too_many_requests)
      expect(json.dig("error", "type")).to eq("too_many_held")
      expect(response.headers["Retry-After"].to_i).to be_positive
      api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 5 } ] }
      expect(response).to have_http_status(:created), response.body
    end

    it "gives a test key a sample checkout page that works with nothing saved" do
      _key, test_token = api_key_for(org, access: "write", mode: "test")
      api_post "/v1/checkouts", token: test_token, body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 2 } ] }
      expect(response).to have_http_status(:created), response.body
      expect(TicketOrder.count).to eq(0)
      url = URI(json["checkout_url"])
      expect(url.path).to start_with("/tickets/checkout/sample/")

      host! "www.example.com"
      get url.path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("This is a sample checkout, made with a test key.", "2 × General", "(sample)")
      expect(TicketOrder.count).to eq(0)
      expect(show.ticket_listing.inventory.remaining(tier: general)).to eq(60)

      get "#{url.path}/done"
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("order.paid", "checkout.expired")

      get "/tickets/checkout/sample/not-a-real-link"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "webhooks" do
    let!(:show) { create(:show, production: production, location: location, date_and_time: night) }
    let(:listing) { show.reload.ticket_listing }
    let(:general) { listing.ticket_tiers.find_by(name: "General") }
    let!(:endpoint) { org.webhook_endpoints.create!(url: "https://example.com/hook", events: %w[checkout.expired show.sold_out], mode: "live") }

    before { selling! }

    it "sends checkout.expired when an API checkout's ten minutes run out unpaid" do
      api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 2 } ] }
      order = TicketOrder.find(json["id"])
      # A hold started on the box office page is nobody's checkout to hear about.
      TicketCheckout.start!(listing: listing, quantities: { general.id => 1 })

      travel_to(11.minutes.from_now) { ExpireTicketHoldsJob.perform_now }
      expect(order.reload.status).to eq("expired")
      deliveries = endpoint.webhook_deliveries.where(event: "checkout.expired")
      expect(deliveries.count).to eq(1)
      expect(deliveries.first.payload.dig("data", "checkout")).to include("id" => order.id, "status" => "expired", "checkout_url" => nil)
    end

    it "sends show.sold_out once, the first time the date sells its last seat" do
      listing.ticket_tiers.each { |tier| tier.update!(quantity: 1) }
      order = TicketCheckout.start!(listing: listing, quantities: listing.ticket_tiers.to_h { |tier| [ tier.id, 1 ] })
      TicketOrderSettlement.settle!(order)
      2.times { TicketingMilestones.check!(listing.reload) }
      deliveries = endpoint.webhook_deliveries.where(event: "show.sold_out")
      expect(deliveries.count).to eq(1)
      expect(deliveries.first.payload.dig("data", "show")).to include("id" => show.id, "status" => "sold_out")
    end
  end

  describe "GET /v1/reports/ticket_sales" do
    it "reports the stretch's sales by show, by date, by ticket type, and by channel" do
      show = create(:show, production: production, location: location, date_and_time: night)
      selling!
      listing = show.reload.ticket_listing
      general = listing.ticket_tiers.find_by(name: "General")
      order = TicketCheckout.start!(listing: listing, quantities: { general.id => 2 }, channel: "api")
      TicketOrderSettlement.settle!(order)

      api_get "/v1/reports/ticket_sales", token: token, params: { group_by: "month" }
      expect(response).to have_http_status(:ok), response.body
      expect(json).to include("basis" => "sale", "group_by" => "month")
      expect(json["summary"]).to include("tickets" => 2, "orders" => 1, "gross_cents" => 4_000)
      expect(json["by_show"].first).to include("show_id" => show.id, "tickets" => 2, "gross_cents" => 4_000)
      expect(json["by_date"].sum { |row| row["tickets"] }).to eq(2)
      expect(json["by_ticket_type"]).to eq([ { "name" => "General", "tickets" => 2, "gross_cents" => 4_000 } ])
      expect(json["by_channel"].first).to include("channel" => "api", "tickets" => 2)
    end

    it "says which dates and words it takes" do
      api_get "/v1/reports/ticket_sales", token: token, params: { basis: "whenever" }
      expect(response).to have_http_status(:bad_request)
      api_get "/v1/reports/ticket_sales", token: token, params: { from: "2026-01-01", to: "2027-06-01" }
      expect(response).to have_http_status(:bad_request)
      api_get "/v1/reports/ticket_sales", token: token, params: { production_id: create(:production, organization: create(:organization)).id }
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "the MCP tool" do
    it "starts a production selling from a connected tool" do
      create(:show, production: production, location: location, date_and_time: night)
      _key, tool_token = ApiKey.issue!(organization: org, name: "Claude", access: "write", kind: "connection", created_by: org.owner)
      host! "mcp.example.com"
      post "/", params: { jsonrpc: "2.0", id: 1, method: "tools/call",
                          params: { name: "set_up_ticketing", arguments: { production_id: production.id, ticket_types: types, fees: "buyer" } } }.to_json,
                headers: { "Authorization" => "Bearer #{tool_token}", "Content-Type" => "application/json" }
      result = JSON.parse(response.body)["result"]
      expect(result["isError"]).to be(false), result.inspect
      expect(result["structuredContent"]).to include("selling" => true, "shows_on_sale" => 1)
    end
  end

  it "documents every piece of it" do
    documented = ApiReference.endpoints.map { |e| [ e.method, e.path ] }
    expect(documented).to include([ "GET", "/box_office" ], [ "PUT", "/box_office" ], [ "POST", "/locations" ], [ "PATCH", "/locations/{id}" ],
                                  [ "GET", "/productions/{id}/ticketing" ], [ "PUT", "/productions/{id}/ticketing" ],
                                  [ "POST", "/shows/{id}/move" ], [ "POST", "/shows/{id}/cancel" ], [ "GET", "/reports/ticket_sales" ])
    expect(WebhookEndpoint::EVENTS).to include("checkout.expired", "show.sold_out")
    expect(ApiReference::GUIDES.map { |g| g[:slug] }).to include("run-your-ticketing-from-your-own-tools")
  end
end
