# frozen_string_literal: true

require "rails_helper"

# What a ticket page tells search engines (schema.org Event; the 1.7 plan's
# §1, step 1). A date's own page carries the Event, with offers that say
# what the ticket page itself says: PreOrder before sales open, SoldOut when
# there's nothing left, and no offers while nothing can be purchased online.
RSpec.describe "A ticket page's Event markup", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Improvised Animorphs", description: "Every scene turns into an animal.") }
  let(:show) { create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 19, min: 30)) }
  let!(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }

  let(:in_stock) { "https://schema.org/InStock" }
  let(:sold_out) { "https://schema.org/SoldOut" }
  let(:pre_order) { "https://schema.org/PreOrder" }

  def date_path(one = listing) = tickets_event_path(org: "starsandgarters", event: one.slug)
  def date_url(one = listing) = tickets_event_url(org: "starsandgarters", event: one.slug)

  def events
    Nokogiri::HTML(response.body).css('script[type="application/ld+json"]').map { |node| JSON.parse(node.text) }.select { |data| data["@type"] == "Event" }
  end

  # The date's page, read: its one Event.
  def event(path = date_path)
    get path
    expect(response).to have_http_status(:ok)
    expect(events.size).to eq(1)
    events.first
  end

  def availabilities(data) = data.fetch("offers").to_h { |offer| [ offer["name"], offer["availability"] ] }

  it "offers each ticket type at the date's own address while it sells, and names no performer" do
    data = event
    expect(data).to include("name" => "Improvised Animorphs", "eventStatus" => "https://schema.org/EventScheduled",
                            "eventAttendanceMode" => "https://schema.org/OfflineEventAttendanceMode")
    expect(data["offers"]).to eq([ { "@type" => "Offer", "name" => "General", "price" => "21.42", "priceCurrency" => "USD",
                                     "availability" => in_stock, "url" => date_url, "validFrom" => listing.created_at.iso8601 } ])
    # The production's own name as a performing group was wrong; who's
    # billed comes with 1.7.
    expect(data).not_to have_key("performer")
  end

  it "says PreOrder before the date's sales open, with when they open" do
    opens = 2.days.from_now.change(usec: 0)
    listing.update!(on_sale_at: opens)

    data = event
    expect(availabilities(data)).to eq("General" => pre_order)
    expect(data["offers"].first["validFrom"]).to eq(opens.iso8601)
  end

  it "says PreOrder for a ticket type whose own sales open later, and leaves out one whose sales are over" do
    opens = 1.day.from_now.change(usec: 0)
    listing.ticket_tiers.create!(name: "Rush", price_cents: 1_000, sales_start_at: opens)
    listing.ticket_tiers.create!(name: "Early Bird", price_cents: 1_500, sales_end_at: 1.hour.ago)

    data = event
    expect(availabilities(data)).to eq("General" => in_stock, "Rush" => pre_order)
    expect(data["offers"].find { |offer| offer["name"] == "Rush" }["validFrom"]).to eq(opens.iso8601)
  end

  it "has no offers while online sales are paused or closed, and the Event stays" do
    %w[paused closed].each do |status|
      listing.update!(status: status)
      data = event
      expect(data).to include("name" => "Improvised Animorphs", "eventStatus" => "https://schema.org/EventScheduled")
      expect(data).not_to have_key("offers")
    end
  end

  it "has no offers once online sales are over for the date" do
    listing.update!(off_sale_at: 1.minute.ago)
    expect(event).not_to have_key("offers")
  end

  it "says SoldOut when a ticket type has none left, and the others are still offered" do
    vip = listing.ticket_tiers.create!(name: "VIP", price_cents: 4_000, quantity: 2)
    order = TicketCheckout.start!(listing: listing, quantities: { vip.id.to_s => "2" })
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_markup_vip")

    expect(availabilities(event)).to eq("General" => in_stock, "VIP" => sold_out)
  end

  # The gap: a type with no count of its own, marked sold out, has no
  # "remaining" to read as zero, so it said InStock.
  it "says SoldOut for every type when the date is sold out, a type with no limit of its own included" do
    general.update!(availability: "sold_out")
    expect(Ticketing::ListingPayload.for(listing.reload)).to include(sold_out: true)

    expect(availabilities(event)).to eq("General" => sold_out)
  end

  it "says SoldOut when the room is full, though no ticket type has a count" do
    show.update!(location_space: show.location.location_spaces.create!(name: "Main Room", capacity: 2))
    order = TicketCheckout.start!(listing: listing.reload, quantities: { general.id.to_s => "2" })
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_markup_room")

    expect(availabilities(event)).to eq("General" => sold_out)
  end

  it "says Cancelled with no offers for a canceled date" do
    show.update!(canceled: true)
    listing.update!(status: "canceled")

    data = event
    expect(data["eventStatus"]).to eq("https://schema.org/EventCancelled")
    expect(data).not_to have_key("offers")
  end

  it "leaves an online-only date out" do
    online = create(:show, :online, production: production, date_and_time: 6.days.from_now.change(hour: 19, min: 30))
    online_listing = TicketListing.create!(show: online, status: "on_sale")
    online_listing.ticket_tiers.create!(name: "General", price_cents: 2_000)

    get date_path(online_listing)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Online")
    expect(events).to be_empty
  end

  # The same event was at two addresses: the production's page marked up its
  # next date, with its own address as the offer's.
  it "has no Event on the production's page, only on a date's own" do
    get tickets_event_path(org: "starsandgarters", event: production.public_key)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("General")
    expect(events).to be_empty
    expect(response.body).not_to include("application/ld+json")

    # The production's page opened on a date names that date's page as its
    # one address, so its Event is that date's.
    data = event(tickets_event_path(org: "starsandgarters", event: production.public_key, date: listing.slug))
    expect(data["offers"].map { |offer| offer["url"] }).to eq([ date_url ])
    expect(response.body.scan(/<link rel="canonical" href="([^"]+)"/).flatten).to eq([ date_url ])
  end
end
