# frozen_string_literal: true

require "rails_helper"

# A ticket page is a page. A crawler asked for
# /tickets/starsandgarters/burly-oke.json?currency=USD (2026-12-23) and got
# an error for a template that doesn't exist; it is "not found" instead.
RSpec.describe "Ticket pages in other formats", type: :request do
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview-rep") } }
  let(:production) { create(:production, organization: org, name: "Community Night") }
  let!(:listing) { TicketListing.create!(show: create(:show, production: production, date_and_time: 6.days.from_now.change(hour: 19)), status: "on_sale") }

  it "answers not found for .json and .xml, on a show's page and the box office's" do
    [ "/tickets/lakeview-rep/#{production.ticket_page_key}.json?currency=USD", "/tickets/lakeview-rep/#{listing.slug}.json",
      "/tickets/lakeview-rep/#{production.ticket_page_key}.xml", "/tickets/lakeview-rep.json" ].each do |path|
      get path
      expect(response).to have_http_status(:not_found), path
      expect(response.body).to be_blank
    end
  end

  it "still serves the page to a browser and to a client that accepts anything" do
    get tickets_event_path(org: "lakeview-rep", event: production.ticket_page_key)
    expect(response).to have_http_status(:ok)

    get tickets_event_path(org: "lakeview-rep", event: production.ticket_page_key), headers: { "Accept" => "*/*" }
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Community Night")
  end
end
