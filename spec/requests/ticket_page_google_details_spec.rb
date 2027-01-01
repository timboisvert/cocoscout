# frozen_string_literal: true

require "rails_helper"

# 1.7, Google (the plan's §1, steps 3 to 6): a moved date says Rescheduled
# with its previous start, who's performing is named when the organization
# typed them, the venue's own details go out, a past date offers nothing,
# and Ticketing settings → On Google says which dates are ready.
RSpec.describe "What Google is told about a date", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:venue) { Venue.create!(name: "The Annoyance", address1: "851 W Belmont Ave", city: "Chicago", state: "IL", postal_code: "60657", lat: 41.94, lng: -87.65) }
  let(:location) { create(:location, organization: org, name: "The Annoyance", address1: "851 W Belmont Ave", city: "Chicago", state: "IL", postal_code: "60657", venue: venue) }
  let(:production) { create(:production, organization: org, name: "Improvised Animorphs") }
  let(:starts) { 5.days.from_now.change(hour: 19, min: 30) }
  let(:show) { create(:show, production: production, location: location, date_and_time: starts) }
  let!(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000) }

  def event
    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response).to have_http_status(:ok)
    Nokogiri::HTML(response.body).css('script[type="application/ld+json"]').map { |node| JSON.parse(node.text) }.find { |data| data["@type"] == "Event" }
  end

  it "remembers the time a date was first announced for" do
    expect(listing.first_starts_at.to_i).to eq(starts.to_i)
    expect(listing.rescheduled_from).to be_nil
    expect(event).to include("eventStatus" => "https://schema.org/EventScheduled")
    expect(event).not_to have_key("previousStartDate")
  end

  it "says Rescheduled with the previous start once the date moves" do
    show.update!(date_and_time: starts + 1.day)

    data = event
    expect(data["eventStatus"]).to eq("https://schema.org/EventRescheduled")
    expect(Time.zone.parse(data["previousStartDate"]).to_i).to eq(starts.to_i)
    expect(Time.zone.parse(data["startDate"]).to_i).to eq((starts + 1.day).to_i)
  end

  it "says Cancelled, never Rescheduled, for a moved date that was then canceled" do
    show.update!(date_and_time: starts + 1.day, canceled: true)

    data = event
    expect(data["eventStatus"]).to eq("https://schema.org/EventCancelled")
    expect(data).not_to have_key("previousStartDate")
  end

  it "gives a draft no first time until it goes public" do
    draft = TicketListing.create!(show: create(:show, production: production, date_and_time: 9.days.from_now), status: "draft")
    expect(draft.first_starts_at).to be_nil

    draft.show.update!(date_and_time: 10.days.from_now.change(usec: 0))
    draft.update!(status: "on_sale")
    expect(draft.first_starts_at.to_i).to eq(draft.show.date_and_time.to_i)
    expect(draft.rescheduled_from).to be_nil
  end

  it "names who's performing: the date's own names, else the production's, else nobody" do
    expect(event).not_to have_key("performer")

    ProductionTicketing.for(production).update!(performers: [ "Ada Lopez", "The Late Crew" ])
    expect(event["performer"]).to eq([ { "@type" => "Person", "name" => "Ada Lopez" }, { "@type" => "Person", "name" => "The Late Crew" } ])

    listing.update!(performers: [ "Sam Okafor" ])
    expect(event["performer"]).to eq([ { "@type" => "Person", "name" => "Sam Okafor" } ])
  end

  it "reads typed names apart at commas and drops the empty ones" do
    expect(TicketListing.performer_names(" Ada Lopez,  The Late Crew ,, Ada Lopez")).to eq([ "Ada Lopez", "The Late Crew" ])
    expect(TicketListing.performer_names(nil)).to eq([])
  end

  it "sends the venue's country, phone, website, place on Google Maps, and coordinates" do
    venue.update!(phone: "(773) 555-0142", website: "https://theannoyance.example", google_place_id: "ChIJabc123")

    place = event["location"]
    expect(place["address"]).to include("addressCountry" => "US", "streetAddress" => "851 W Belmont Ave")
    expect(place).to include("telephone" => "(773) 555-0142", "url" => "https://theannoyance.example",
                             "sameAs" => "https://www.google.com/maps/place/?q=place_id:ChIJabc123")
    expect(place["geo"]).to include("latitude" => 41.94, "longitude" => -87.65)
  end

  it "uses the organization's own website as the organizer's address when it has one" do
    expect(event["organizer"]["url"]).to eq(tickets_box_office_url(org: "starsandgarters"))

    org.update!(email_website_url: "https://starsandgarters.example")
    expect(event["organizer"]["url"]).to eq("https://starsandgarters.example")
  end

  it "keeps a past date's page up with nothing for sale" do
    travel_to(starts + 3.hours) do
      data = event
      expect(data["name"]).to eq("Improvised Animorphs")
      expect(data).not_to have_key("offers")
    end
  end

  describe "Ticketing settings → On Google" do
    let(:readiness) { Ticketing::GoogleReadiness.new(profile) }

    it "lists a date with no picture as needing a look, and an online date as left out" do
      online = TicketListing.create!(show: create(:show, production: production, location: nil, is_online: true, date_and_time: 6.days.from_now), status: "on_sale")

      rows = readiness.need_a_look.to_h { |row| [ row.listing.id, row ] }
      expect(rows[listing.id].problem).to eq("It has no picture. Google wants one at least 720 pixels wide.")
      expect(rows[listing.id].left_out).to be(false)
      expect(rows[online.id].problem).to start_with("It's online only.")
      expect(rows[online.id].left_out).to be(true)
      expect(readiness.ready).to be_empty
    end

    it "counts a date as ready once it has a venue, a picture, and an end time" do
      show.poster.attach(io: Rails.root.join("spec/fixtures/files/test_image.png").open, filename: "poster.png", content_type: "image/png")
      expect(readiness.need_a_look.map(&:problem)).to eq([ "It has no end time." ])

      show.update!(duration_minutes: 90)
      fresh = Ticketing::GoogleReadiness.new(profile)
      expect(fresh.ready.map(&:listing)).to eq([ listing ])
      expect(fresh.need_a_look).to be_empty
    end

    it "shows the page: what's ready, what needs a look, the sitemap, and the Who's performing field" do
      create(:organization_role, :manager, user: owner, organization: org)
      post handle_signin_path, params: { email_address: owner.email_address, password: password }
      get manage_path

      get manage_ticketing_settings_section_path(section: "google")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("On Google", "No dates are ready for Google yet", "1 date needs a look", "It has no picture.",
                                       "sitemap-tickets-starsandgarters.xml", "What Google is told")
      expect(response.body).not_to include("listed on Google")

      patch manage_update_production_ticketing_path(production, section: "sales"), params: { production_ticketing: { performers: "Ada Lopez, The Late Crew" } }
      expect(ProductionTicketing.find_by!(production_id: production.id).performers).to eq([ "Ada Lopez", "The Late Crew" ])
    end

    it "leaves out drafts, past dates, and canceled dates" do
      TicketListing.create!(show: create(:show, production: production, location: location, date_and_time: 7.days.from_now), status: "draft")
      listing.show.update!(canceled: true)

      expect(readiness.rows).to be_empty
    end
  end
end
