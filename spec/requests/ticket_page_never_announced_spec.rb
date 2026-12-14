# frozen_string_literal: true

require "rails_helper"

# Canceling a show marks every one of its dates "canceled", a draft
# included. A draft was never announced, so its page isn't for the public
# to read "This show was canceled" on; a date that was public keeps its
# page, which says so. first_public_at records which is which.
RSpec.describe "A canceled date's ticket page", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Winter Follies") }
  let(:show) { create(:show, production: production, date_and_time: 5.days.from_now) }

  def listing_as(status)
    TicketListing.create!(show: show, status: status).tap { |listing| listing.ticket_tiers.create!(name: "General", price_cents: 2_200) }
  end

  def cancel_show!
    show.update!(canceled: true)
    TicketShowCancellation.cancel_shows!([ show ], subject: "", body: "", by: nil, refund: true)
  end

  def page_of(listing) = tickets_event_path(org: "starsandgarters", event: listing.slug)

  it "is not found for a draft that was canceled with its show" do
    listing = listing_as("draft")
    cancel_show!

    expect(listing.reload.status).to eq("canceled")
    expect(listing.first_public_at).to be_nil
    expect(listing).not_to be_announced
    get page_of(listing)
    expect(response).to have_http_status(:not_found)
  end

  it "stays up, and says the show was canceled, for a date that was on sale" do
    listing = listing_as("on_sale")
    expect(listing.first_public_at).to be_present
    cancel_show!

    expect(listing.reload).to be_announced
    get page_of(listing)
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("canceled")
  end

  it "records the first time a date goes public, and keeps it" do
    listing = listing_as("draft")
    expect(listing.first_public_at).to be_nil

    travel_to(2.days.ago) { listing.update!(status: "on_sale") }
    first = listing.reload.first_public_at
    expect(first).to be_within(1.minute).of(2.days.ago)

    listing.update!(status: "paused")
    listing.update!(status: "on_sale")
    expect(listing.reload.first_public_at).to eq(first)
  end

  it "leaves a never-announced canceled date out of the sitemap and the embed feed, and lists one that was on sale" do
    hidden = listing_as("draft")
    cancel_show!
    other_show = create(:show, production: production, date_and_time: 6.days.from_now)
    shown = TicketListing.create!(show: other_show, status: "on_sale")
    shown.ticket_tiers.create!(name: "General", price_cents: 2_200)
    other_show.update!(canceled: true)
    TicketShowCancellation.cancel_shows!([ other_show ], subject: "", body: "", by: nil, refund: true)

    listed = Ticketing::Sitemap.dates(org.ticket_listings)
    expect(listed).to include(shown)
    expect(listed).not_to include(hidden)
    expect(TicketEmbedFeed.find(profile, hidden.slug)&.chosen).to be_nil
  end
end
