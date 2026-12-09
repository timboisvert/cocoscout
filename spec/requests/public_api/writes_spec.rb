# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Public API writes", type: :request do
  let(:org) { create(:organization, :pro, name: "The Basement") }
  let(:production) { create(:production, organization: org, name: "Late Night Sketch") }
  let(:show) { create(:show, production: production, date_and_time: 3.days.from_now.change(hour: 20)) }
  let(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 10) }
  let(:key_and_token) { api_key_for(org, access: "write") }
  let(:key) { key_and_token.first }
  let(:token) { key_and_token.last }

  describe "POST /v1/shows" do
    it "takes the place, room, and length of the production's latest date unless given" do
      show.update!(duration_minutes: 75)
      api_post "/v1/shows", token: token, body: { production_id: production.id, starts_at: 10.days.from_now.change(hour: 20).iso8601 }
      expect(response).to have_http_status(:created), response.body
      added = Show.find(json["id"])
      expect(added).to have_attributes(location_id: show.location_id, duration_minutes: 75)
    end
  end

  describe "POST /v1/checkouts" do
    # The buyer pays on the box office's checkout page, so it has to be open.
    before { TicketingProfile.for(org).update!(enabled: true) }

    it "holds seats and gives a link where the buyer pays" do
      api_post "/v1/checkouts", token: token,
                                body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 2 } ], buyer: { name: "Jordan Lee", email: "jordan@example.com" } }
      expect(response).to have_http_status(:created), response.body
      expect(json).to include("status" => "holding")
      expect(json["checkout_url"]).to include("/tickets/checkout/")
      order = TicketOrder.find(json["id"])
      expect(order.api_key).to eq(key)
      expect(order.buyer_email).to eq("jordan@example.com")
      expect(listing.inventory.remaining(tier: general)).to eq(8)
    end

    it "says plainly when there aren't enough seats" do
      api_post "/v1/checkouts", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 11 } ] }
      expect(response).to have_http_status(:unprocessable_content)
      expect(json.dig("error", "type")).to eq("cannot_sell")
    end

    it "returns the same checkout for a retried Idempotency-Key" do
      body = { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 1 } ] }
      api_post "/v1/checkouts", token: token, body: body, headers: { "Idempotency-Key" => "abc-123" }
      first = json["id"]
      api_post "/v1/checkouts", token: token, body: body, headers: { "Idempotency-Key" => "abc-123" }
      expect(json["id"]).to eq(first)
      expect(response.headers["Idempotent-Replayed"]).to eq("true")
      expect(TicketOrder.where(api_key: key).count).to eq(1)
    end
  end

  describe "POST /v1/orders (paid elsewhere)" do
    it "records real tickets without moving money" do
      api_post "/v1/orders", token: token,
                             body: { show_id: show.id, paid: "elsewhere", tickets: [ { ticket_type_id: general.id, quantity: 2 } ],
                                     buyer: { name: "Sam Reyes", email: "sam@example.com" }, email_tickets: false }
      expect(response).to have_http_status(:created), response.body
      expect(json).to include("status" => "paid", "channel" => "elsewhere", "paid_where" => "elsewhere", "fees_cents" => 0)
      expect(json["tickets"].size).to eq(2)
      order = TicketOrder.find(json["id"])
      expect(order.money_path).to eq("external")
      expect(order.platform_fee_cents).to eq(0)
      expect(listing.inventory.remaining(tier: general)).to eq(8)
    end

    it "points buyers who pay on CocoScout at checkouts" do
      api_post "/v1/orders", token: token, body: { show_id: show.id, tickets: [ { ticket_type_id: general.id, quantity: 1 } ] }
      expect(response).to have_http_status(:bad_request)
      expect(json.dig("error", "message")).to include("POST /v1/checkouts")
    end
  end

  describe "POST /v1/comps" do
    it "issues comps against the date" do
      api_post "/v1/comps", token: token,
                            body: { show_id: show.id, guests: [ { name: "Dana Ortiz", email: "dana@example.com", ticket_type_id: general.id, quantity: 2 } ], email_tickets: false }
      expect(response).to have_http_status(:created), response.body
      order = TicketOrder.find(json["data"].first["id"])
      expect(order.channel).to eq("comp")
      expect(order.api_key).to eq(key)
      expect(order.note).to include("Spec key (API)")
    end
  end

  describe "check-in" do
    it "admits a ticket once, and takes it back" do
      order = Api::ElsewhereSale.record!(listing: listing, quantities: { general.id => 1 }, buyer_name: "Sam", buyer_email: nil, api_key: key, email_tickets: false)
      code = order.tickets.first.code
      api_post "/v1/tickets/#{code}/check_in", token: token
      expect(json["result"]).to eq("admitted")
      api_post "/v1/tickets/#{code}/check_in", token: token
      expect(response).to have_http_status(:unprocessable_content)
      expect(json["result"]).to eq("already")
      api_post "/v1/tickets/#{code}/check_in", token: token, method: :delete
      expect(json["result"]).to eq("unchecked")
      expect(order.tickets.first.reload.status).to eq("valid")
    end
  end

  describe "followers" do
    it "adds to the main list and never re-adds someone who unsubscribed" do
      api_post "/v1/followers", token: token, body: { email: "fan@example.com", name: "Pat" }
      expect(response).to have_http_status(:created), response.body
      expect(json["lists"].first["result"]).to eq("added")
      follower = org.followers.find_by(email: "fan@example.com")
      expect(follower.follower_sources.last.kind).to eq("api")

      api_post "/v1/followers/#{follower.id}/unsubscribe", token: token
      expect(json["status"]).to eq("unsubscribed")
    end
  end

  describe "discount codes" do
    it "makes, changes, and removes a code" do
      api_post "/v1/discount_codes", token: token, body: { code: "sketch5", kind: "fixed", amount_cents: 500, production_id: production.id, max_uses: 30 }
      expect(response).to have_http_status(:created), response.body
      expect(json).to include("code" => "SKETCH5", "amount_cents" => 500, "max_uses" => 30)
      id = json["id"]
      api_post "/v1/discount_codes/#{id}", token: token, body: { max_uses: 40 }, method: :patch
      expect(json["max_uses"]).to eq(40)
      api_post "/v1/discount_codes/#{id}", token: token, method: :delete
      expect(json["deleted"]).to be(true)
    end
  end

  describe "test keys" do
    it "answers like a live key and keeps nothing" do
      _key, test_token = api_key_for(org, access: "write", mode: "test")
      expect do
        api_post "/v1/orders", token: test_token,
                               body: { show_id: show.id, paid: "elsewhere", tickets: [ { ticket_type_id: general.id, quantity: 2 } ], buyer: { name: "Test", email: "t@example.com" } }
      end.not_to change(TicketOrder, :count)
      expect(response).to have_http_status(:created), response.body
      expect(json["tickets"].size).to eq(2)
    end
  end

  describe "a production's tagline" do
    it "is set and changed with the name and description, and read back" do
      api_post "/v1/productions", token: token, body: { name: "Holiday Special", tagline: " A Holiday  Sketch Show ", description: "Songs and stunts." }
      expect(response).to have_http_status(:created), response.body
      expect(json).to include("name" => "Holiday Special", "tagline" => "A Holiday Sketch Show", "description" => "Songs and stunts.")

      api_post "/v1/productions/#{json['id']}", token: token, method: :patch, body: { tagline: "Now With Ghosts" }
      expect(json).to include("name" => "Holiday Special", "tagline" => "Now With Ghosts")
      api_post "/v1/productions/#{json['id']}", token: token, method: :patch, body: { tagline: "" }
      expect(json["tagline"]).to be_nil
    end
  end

  describe "webhooks" do
    # What an organization's own website listens for to rebuild itself with
    # the new words or picture (Tim, 2026-11-30).
    it "queues production.changed when the name, tagline, description, or main poster changes, and not for anything else" do
      endpoint = org.webhook_endpoints.create!(url: "https://example.com/hooks", events: [ "production.changed" ])
      changed = -> { endpoint.webhook_deliveries.order(:id).map { |d| d.payload.dig("data", "changed") } }

      production.update!(tagline: "New sketches every week")
      production.update!(description: "Twelve sketches.")
      production.update!(name: "Later Night Sketch", contact_email: "hello@example.com")
      expect(changed.call).to eq([ [ "tagline" ], [ "description" ], [ "name" ] ])
      expect(endpoint.webhook_deliveries.last.event).to eq("production.changed")
      expect(endpoint.webhook_deliveries.last.payload.dig("data", "production")).to include("id" => production.id, "name" => "Later Night Sketch", "tagline" => "New sketches every week")

      expect { Production.find(production.id).update!(contact_email: "other@example.com") }.not_to change { endpoint.webhook_deliveries.count }

      poster = production.posters.create!(image: fixture_file_upload("test_image.png", "image/png"))
      expect(changed.call.last).to eq([ "poster" ])
      expect { production.posters.create!(name: "A spare") }.not_to change { endpoint.webhook_deliveries.count }
      expect { poster.destroy! }.to change { endpoint.webhook_deliveries.count }.by(1)
    end

    # A date's own art on the organization's website (Tim, 2026-11-30:
    # "changing a show image should fire a webhook").
    it "queues show.changed when a date's own poster is put on, replaced or taken off, and not for anything else" do
      endpoint = org.webhook_endpoints.create!(url: "https://example.com/hooks", events: [ "show.changed" ])
      changed = -> { endpoint.webhook_deliveries.order(:id).map { |d| d.payload.dig("data", "changed") } }
      image = -> { fixture_file_upload("test_image.png", "image/png") }

      show.poster.attach(image.call)
      expect(changed.call).to eq([ [ "poster" ] ])
      expect(endpoint.webhook_deliveries.last.event).to eq("show.changed")
      expect(endpoint.webhook_deliveries.last.payload.dig("data", "show")).to include("id" => show.id)
      expect(endpoint.webhook_deliveries.last.payload.dig("data", "show", "poster_url")).to include("/rails/active_storage/representations/")

      Show.find(show.id).update!(poster: image.call, secondary_name: "Late show")
      expect(changed.call.last).to contain_exactly("secondary_name", "poster")
      Show.find(show.id).update!(secondary_name: "Later show")
      expect(changed.call.last).to eq([ "secondary_name" ])
      expect { Show.find(show.id).update!(notes: "Bring the fog machine.") }.not_to change { endpoint.webhook_deliveries.count }

      bare = Show.find(show.id)
      bare.poster.purge
      expect { bare.publish_poster_change }.to change { endpoint.webhook_deliveries.count }.by(1)
      expect(changed.call.last).to eq([ "poster" ])
      expect(endpoint.webhook_deliveries.last.payload.dig("data", "show", "poster_url")).to be_nil
    end

    it "queues show.changed when a date's own title, tagline or description changes, and a show says them" do
      endpoint = org.webhook_endpoints.create!(url: "https://example.com/hooks", events: [ "show.changed" ])
      changed = -> { endpoint.webhook_deliveries.order(:id).map { |d| d.payload.dig("data", "changed") } }
      listing

      Show.find(show.id).update!(tagline: "  Sing along,  loudly ")
      Show.find(show.id).update!(description: "<div>Snow and songs.</div>")
      TicketListing.find(listing.id).update!(title: "White Christmas", door_note: "Doors at 7")
      expect(changed.call).to eq([ [ "tagline" ], [ "description" ], [ "title" ] ])
      expect(endpoint.webhook_deliveries.last.event).to eq("show.changed")
      expect(endpoint.webhook_deliveries.last.payload.dig("data", "show")).to include("id" => show.id, "tagline" => "Sing along, loudly", "description" => "Snow and songs.")
      expect { TicketListing.find(listing.id).update!(door_note: "Doors at 6:30", max_per_order: 4) }.not_to change { endpoint.webhook_deliveries.count }

      api_get "/v1/shows/#{show.id}", token: token
      expect(json).to include("tagline" => "Sing along, loudly", "description" => "Snow and songs.", "poster_url" => nil, "own" => %w[tagline description])
      expect(Show.find(show.id).tap { |date| date.tagline = "x" * 151 }).not_to be_valid

      # Without its own, a show says its production's: whichever is set deepest.
      production.update!(tagline: "A holiday sing-along", description: "Every carol you know.")
      Show.find(show.id).update!(tagline: nil, description: nil)
      api_get "/v1/shows/#{show.id}", token: token
      expect(json).to include("tagline" => "A holiday sing-along", "description" => "Every carol you know.", "own" => [])
    end

    it "queues order.paid for the organization's endpoints" do
      endpoint = org.webhook_endpoints.create!(url: "https://example.com/hooks", events: [ "order.paid" ])
      order = Api::ElsewhereSale.record!(listing: listing, quantities: { general.id => 1 }, buyer_name: "Sam", buyer_email: nil, api_key: key, email_tickets: false)
      TicketingAfterSaleJob.perform_now(order.id)
      delivery = endpoint.webhook_deliveries.last
      expect(delivery.event).to eq("order.paid")
      expect(delivery.payload.dig("data", "order", "code")).to eq(order.code)
    end

    it "never delivers into a private network" do
      %w[10.0.0.5 127.0.0.1 169.254.169.254 172.20.1.1 192.168.1.10 ::1 fd00::1].each do |ip|
        expect(WebhookDeliveryJob.private_address?(ip)).to be(true), ip
      end
      expect(WebhookDeliveryJob.private_address?("93.184.215.14")).to be(false)

      allow(Rails.env).to receive_messages(development?: false, test?: false)
      allow(Resolv).to receive(:getaddresses).with("internal.example.com").and_return([ "10.0.0.5" ])
      expect { WebhookDeliveryJob.public_address_for("internal.example.com") }.to raise_error(WebhookDeliveryJob::PrivateAddress)
      allow(Resolv).to receive(:getaddresses).with("hooks.example.com").and_return([ "93.184.215.14" ])
      expect(WebhookDeliveryJob.public_address_for("hooks.example.com")).to eq("93.184.215.14")
    end

    it "signs deliveries" do
      header = Webhooks::Signature.header("whsec_x", "{}", at: Time.zone.at(1_700_000_000))
      expect(header).to eq("t=1700000000,v1=#{OpenSSL::HMAC.hexdigest('SHA256', 'whsec_x', '1700000000.{}')}")
    end
  end
end
