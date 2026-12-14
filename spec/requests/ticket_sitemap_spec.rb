# frozen_string_literal: true

require "rails_helper"

# The ticket sitemap (the 1.7 plan's §1, Google, step 2): /sitemap.xml is an
# index with one sitemap per organization that sells tickets; each lists the
# box office page, the productions' ticket pages, and every public date's
# own page that's coming up, canceled ones included. Past dates, drafts, and
# everything that isn't a public page are left out.
RSpec.describe "The ticket sitemap", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:animorphs) { create(:production, organization: org, name: "Improvised Animorphs") }
  let(:holly) { create(:production, organization: org, name: "The Holly Problem") }

  let(:base) { "http://www.example.com" }

  def date_for(production, at, status: "on_sale", **show_attributes)
    show = create(:show, production: production, date_and_time: at, **show_attributes)
    listing = TicketListing.create!(show: show, status: status)
    listing.ticket_tiers.create!(name: "General", price_cents: 2_000)
    listing
  end

  def cancel(listing)
    listing.show.update!(canceled: true)
    listing.update!(status: "canceled")
  end

  def purchase(listing)
    order = TicketCheckout.start!(listing: listing, quantities: { listing.ticket_tiers.first.id.to_s => "1" })
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_#{SecureRandom.hex(4)}")
  end

  def xml = Nokogiri::XML(response.body) { |config| config.strict }.tap(&:remove_namespaces!)
  def locs = xml.xpath("//loc").map(&:text)
  def lastmod_of(loc) = xml.xpath("//*[loc='#{loc}']/lastmod").text
  def date_url(listing) = "#{base}#{tickets_event_path(org: 'starsandgarters', event: listing.slug)}"
  def production_url(production) = "#{base}#{tickets_event_path(org: 'starsandgarters', event: production.public_key)}"

  it "is named in robots.txt, beside the mics one" do
    robots = File.read(Rails.root.join("public/robots.txt"))
    expect(robots).to match(%r{^Sitemap: https://cocoscout\.com/sitemap\.xml$})
    expect(robots).to match(%r{^Sitemap: https://cocoscout\.com/mics/sitemap\.xml$})
  end

  it "indexes one sitemap per organization that sells tickets, and none for one that doesn't" do
    date_for(animorphs, 5.days.from_now)
    quiet = create(:organization, :pro, name: "Quiet House")
    TicketingProfile.for(quiet).update!(enabled: true, slug: "quiethouse")
    closed = create(:organization, :pro, name: "Not Selling")
    TicketingProfile.for(closed).update!(enabled: false, slug: "notselling")

    get "/sitemap.xml"
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/xml")
    expect(xml.root.name).to eq("sitemapindex")
    expect(locs).to eq([ "#{base}/sitemap-tickets-quiethouse.xml", "#{base}/sitemap-tickets-starsandgarters.xml" ])
    expect(xml.xpath("//lastmod").map(&:text)).to all(match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/))

    # An enabled box office with no dates yet still has its own page.
    get "/sitemap-tickets-quiethouse.xml"
    expect(locs).to eq([ "#{base}/tickets/quiethouse" ])

    get "/sitemap-tickets-notselling.xml"
    expect(response).to have_http_status(:not_found)
    get "/sitemap-tickets-never-was.xml"
    expect(response).to have_http_status(:not_found)
  end

  it "lists the box office, each production with a date coming up, and every public date, canceled ones included; past dates and drafts are left out" do
    on_sale = date_for(animorphs, 5.days.from_now.change(hour: 19, min: 30))
    paused = date_for(animorphs, 6.days.from_now.change(hour: 19, min: 30), status: "paused")
    closed = date_for(animorphs, 7.days.from_now.change(hour: 19, min: 30), status: "closed")
    online = date_for(animorphs, 8.days.from_now.change(hour: 19, min: 30), location: nil, is_online: true, online_location_info: "https://example.com/stream")
    draft = date_for(animorphs, 9.days.from_now.change(hour: 19, min: 30), status: "draft")
    past = date_for(animorphs, 2.days.ago.change(hour: 19, min: 30))
    # The Holly Problem: one date canceled after it sold, one canceled as a
    # draft nobody ever saw, and one long past and canceled.
    canceled = date_for(holly, 10.days.from_now.change(hour: 19, min: 30))
    purchase(canceled)
    cancel(canceled)
    never_public = date_for(holly, 11.days.from_now.change(hour: 19, min: 30), status: "draft")
    cancel(never_public)
    past_canceled = date_for(holly, 12.days.from_now.change(hour: 19, min: 30))
    purchase(past_canceled)
    cancel(past_canceled)
    past_canceled.show.update_columns(date_and_time: 3.days.ago.change(hour: 19, min: 30))

    get "/sitemap-tickets-starsandgarters.xml"
    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/xml")
    expect(xml.root.name).to eq("urlset")
    # The box office, the one production with dates to choose (a production
    # with only a canceled date has no page worth finding), then the dates,
    # soonest first. Nothing else: no embed, order, checkout, or door page.
    expect(locs).to eq([ "#{base}/tickets/starsandgarters", production_url(animorphs),
                         date_url(on_sale), date_url(paused), date_url(closed), date_url(online), date_url(canceled) ])
    expect(locs).not_to include(date_url(draft), date_url(past), date_url(never_public), date_url(past_canceled), production_url(holly))

    # Every page it lists is a public page.
    locs.each do |loc|
      get loc
      expect(response).to have_http_status(:ok), loc
    end
  end

  it "says when each page last changed: the date, its show, or its ticket types, whichever is latest" do
    listing = date_for(animorphs, 5.days.from_now.change(hour: 19, min: 30))
    other = date_for(animorphs, 6.days.from_now.change(hour: 19, min: 30))
    listing.update_columns(updated_at: 3.days.ago)
    listing.show.update_columns(updated_at: 4.days.ago)
    listing.ticket_tiers.first.update_columns(updated_at: 5.days.ago)
    [ other, other.show, other.ticket_tiers.first, profile ].each { |record| record.update_columns(updated_at: 10.days.ago) }

    read = lambda do
      get "/sitemap-tickets-starsandgarters.xml"
      lastmod_of(date_url(listing))
    end
    expect(read.call).to eq(listing.reload.updated_at.utc.iso8601)

    # A new price is a change to the date's page.
    changed = 2.hours.ago.change(usec: 0)
    listing.ticket_tiers.first.update_columns(price_cents: 2_500, updated_at: changed)
    expect(read.call).to eq(changed.utc.iso8601)
    # The box office and the production's page changed with it; the other date didn't.
    expect(lastmod_of("#{base}/tickets/starsandgarters")).to eq(changed.utc.iso8601)
    expect(lastmod_of(production_url(animorphs))).to eq(changed.utc.iso8601)
    expect(lastmod_of(date_url(other))).to eq(other.reload.updated_at.utc.iso8601)

    # The show moving is one too, and the index says the organization's sitemap changed.
    moved = 1.hour.ago.change(usec: 0)
    listing.show.update_columns(updated_at: moved)
    expect(read.call).to eq(moved.utc.iso8601)
    get "/sitemap.xml"
    expect(lastmod_of("#{base}/sitemap-tickets-starsandgarters.xml")).to eq(moved.utc.iso8601)
  end
end
