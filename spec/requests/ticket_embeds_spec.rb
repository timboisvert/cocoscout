# frozen_string_literal: true

require "rails_helper"

# Selling on the theater's own website: one script turns a tag into a framed
# box office, and the framed pages keep embed mode all the way through
# checkout.
RSpec.describe "Ticketing embed", type: :request do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:show) { create(:show, production: create(:production, organization: org, name: "Improvised Animorphs"), date_and_time: 5.days.from_now) }
  let!(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60) }

  it "serves the one script, pointing back at this site" do
    get tickets_embed_script_path
    expect(response.media_type).to eq("text/javascript")
    expect(response.body).to include("data-cocoscout-tickets").and include("/tickets/embed/").and include("http://www.example.com")
    expect(response.headers["Cache-Control"]).to include("public")
  end

  it "lets any site frame the embed pages, and keeps embed mode on every link" do
    get tickets_embed_box_office_path(org: "starsandgarters")
    expect(response).to have_http_status(:ok)
    expect(response.headers["X-Frame-Options"]).to be_nil
    expect(response.headers["Content-Security-Policy"]).to eq("frame-ancestors *")
    expect(response.body).to include("cocoscout:height")
    expect(response.body).to include(tickets_event_path(org: "starsandgarters", event: listing.slug, embed: "1"))
  end

  it "keeps the ordinary pages unframeable" do
    get tickets_box_office_path(org: "starsandgarters")
    expect(response.headers["X-Frame-Options"]).to eq("SAMEORIGIN")
  end

  it "carries embed mode through checkout" do
    get tickets_embed_event_path(org: "starsandgarters", event: listing.slug)
    expect(response.body).to include('name="embed"')

    post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug),
         params: { quantities: { general.id => 1 }, embed: "1" }
    order = TicketOrder.last
    expect(response).to redirect_to(tickets_checkout_path(token: order.token, embed: "1"))

    follow_redirect!
    expect(response.headers["X-Frame-Options"]).to be_nil
    expect(response.body).to include(tickets_checkout_done_url(token: order.token, embed: "1"))
  end

  it "keeps the Your website tab off Ticketing settings until embeds are ready to offer" do
    admin = create(:user, email_address: "boisvert@gmail.com", password: "Password123!")
    create(:organization_role, :manager, user: admin, organization: org)
    post handle_signin_path, params: { email_address: admin.email_address, password: "Password123!" }
    get manage_path

    get manage_ticketing_settings_section_path(section: "embed")
    expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "box_office"))
    follow_redirect!
    expect(response.body).not_to include("Your website")
    get manage_ticketing_path
    expect(response.body).not_to include("Embed on your website")
  end

  describe "the ticket card (data-view=\"card\")" do
    it "is in the script, with the paid event and CocoScout.checkout" do
      get tickets_embed_script_path
      expect(response.body).to include('"card"', "cocoscout:open", "cocoscout:paid", "cocoscout:closed", "CocoScout.checkout")
    end

    it "shows one date with its ticket types, and hands checkout to the page" do
      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, view: "card")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("General", 'name="card"', "Continue to checkout")
      expect(response.body).not_to include("About the show")

      post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug),
           params: { quantities: { general.id => 2 }, embed: "1", card: "1" }
      order = TicketOrder.last
      expect(response).to redirect_to(tickets_checkout_path(token: order.token, embed: "1", card: "1"))
      follow_redirect!
      expect(response.body).to include("cocoscout:open")
    end

    it "is the rail for many dates, a tile for one, and choosing a date stays in the card" do
      later = TicketListing.create!(show: create(:show, production: show.production, date_and_time: 12.days.from_now), status: "on_sale")
      later.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60)

      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, view: "card", checkout: "page")
      html = response.body
      expect(html).to include('data-controller="ticket-rail"', "data-chosen-date", "Continue to checkout")
      expect(html).not_to include('data-controller="ticket-calendar"', "sm:hidden")
      key = show.production.ticket_page_key
      expect(html).to include(CGI.escapeHTML(tickets_embed_event_path(org: "starsandgarters", event: key, date: later.slug, view: "card", checkout: "page")))

      get tickets_embed_event_path(org: "starsandgarters", event: key, date: later.slug, view: "card")
      expect(response.body).to include(later.show.date_and_time.strftime("%A, %B %-d · %-l:%M %p"), 'name="card"')

      later.update!(status: "draft")
      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, view: "card")
      expect(response.body).to include("data-only-date", "The only date for this show")
      expect(response.body).not_to include('data-controller="ticket-rail"')
    end

    it "opens checkout in a new tab with data-checkout=\"page\"" do
      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, view: "card", checkout: "page")
      expect(response.body).to include('target="_blank"')
      expect(response.body).not_to include('name="card"')
    end
  end

  it "tells the organization's page when an embedded order is paid, as a script the browser can run" do
    order = Api::ElsewhereSale.record!(listing: listing, quantities: { general.id => 2 }, buyer_name: "Sam", buyer_email: nil,
                                       api_key: nil, email_tickets: false)
    get tickets_order_path(token: order.token, embed: "1")
    expect(response.body).to include(%(postMessage({"type":"cocoscout:paid","order_code":"#{order.code}","tickets":2}, "*")))
    expect(response.body).not_to include("&quot;cocoscout:paid")
  end
end
