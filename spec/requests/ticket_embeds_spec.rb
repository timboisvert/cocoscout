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

  it "has every widget's snippet, with a real show, on the Embed tab for when it comes back" do
    Current.organization = org
    html = CGI.unescapeHTML(ApplicationController.render(partial: "manage/ticketing_settings/sections/embed", locals: { ticketing_profile: profile }))
    key = show.production.ticket_page_key
    expect(html).to include(%(data-view="link"), %(data-event="#{key}" data-view="button"), %(data-event="#{key}"></div>), %(data-view="dates"),
                            %(data-date="#{ShortLink.date_suffix(show)}" data-view="tickets"), %(data-view="full"), %(data-view="box-office"))
  ensure
    Current.reset
  end

  describe "the seven views in the script" do
    it "has every view, the in-page look, and the paid event and CocoScout.checkout" do
      get tickets_embed_script_path
      expect(response.body).to include('"link", "button", "single", "dates", "tickets", "full", "box-office"', 'view === "card"', 'view === "next"',
                                       'attr(el, "data-heading", "")',
                                       ".cocoscout-button{", ".cocoscout-single{", ".cocoscout-dates{", "--cocoscout-button-bg", "--cocoscout-button-fg",
                                       "--cocoscout-radius", "--cocoscout-card-bg", "--cocoscout-border", "--cocoscout-muted", '".json"',
                                       "data-sold-out-label", "data-empty-text", "data-more-label", "data-date-style", "data-code",
                                       "cocoscout:open", "cocoscout:paid", "cocoscout:closed", "CocoScout.checkout")
    end
  end

  describe "the feed the in-page views draw from" do
    let(:production) { show.production }

    it "lists the show's upcoming dates on sale, with nothing private, for any site to read" do
      sold_out = TicketListing.create!(show: create(:show, production: production, date_and_time: 9.days.from_now.change(hour: 19, min: 30)), status: "on_sale")
      sold_out.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60, availability: "sold_out")
      TicketListing.create!(show: create(:show, production: production, date_and_time: 10.days.from_now), status: "paused")
      TicketListing.create!(show: create(:show, production: production, date_and_time: 11.days.from_now), status: "draft")
      TicketListing.create!(show: create(:show, production: production, date_and_time: 12.days.from_now, canceled: true), status: "on_sale")

      get tickets_embed_feed_path(org: "starsandgarters", event: production.ticket_page_key)
      expect(response).to have_http_status(:ok)
      expect(response.headers["Access-Control-Allow-Origin"]).to eq("*")
      expect(response.headers["Cache-Control"]).to include("public", "max-age=60")
      body = response.parsed_body
      expect(body).to include("title" => "Improvised Animorphs", "page" => production.ticket_page_key, "selected" => nil, "count" => 2)
      expect(body["colors"]).to eq("background" => "#ffffff", "button" => "#ec4899", "heading" => "#111827", "text" => "#4b5563",
                                   "button_text" => "#ffffff", "standard" => true)
      expect(body["dates"].map { |d| d["slug"] }).to eq([ listing.slug, sold_out.slug ])
      expect(body["dates"].map { |d| d["sold_out"] }).to eq([ false, true ])
      starts = sold_out.show.date_and_time.in_time_zone(org.time_zone.presence || TimeZones.default)
      expect(body["dates"].last).to include("key" => starts.strftime("%b-%-d").downcase, "long" => starts.strftime("%A, %B %-d, %Y"),
                                            "short" => starts.strftime("%a, %b %-d"), "time" => starts.strftime("%-l:%M %p"))
      expect(response.body).not_to include("price", "2000", "remaining", "email")
    end

    it "names the date a date's own address points at" do
      get tickets_embed_feed_path(org: "starsandgarters", event: listing.slug)
      expect(response.parsed_body).to include("selected" => listing.slug, "page" => show.production.ticket_page_key)
    end

    it "carries the ticket page colors the widgets start from" do
      profile.update!(page_button_color: "#ffffff", page_background_color: "#000000")
      get tickets_embed_feed_path(org: "starsandgarters", event: show.production.ticket_page_key)
      expect(response.parsed_body["colors"]).to include("background" => "#000000", "button" => "#ffffff", "button_text" => "#111827", "standard" => false)
    end

    it "is not found for a show that isn't there, or a box office that isn't open" do
      get tickets_embed_feed_path(org: "starsandgarters", event: "nothing-here")
      expect(response).to have_http_status(:not_found)
      profile.update!(enabled: false)
      get tickets_embed_feed_path(org: "starsandgarters", event: show.production.ticket_page_key)
      expect(response).to have_http_status(:not_found)
    end
  end

  # The organization's own website shows the production the way CocoScout has
  # it, and rebuilds itself when that changes (Tim, 2026-11-30).
  describe "what the show says about itself (about.json)" do
    let(:production) { show.production }

    it "gives the name, tagline, description and poster, fresh every time, for any site to read" do
      production.update!(tagline: "  Kids who turn into   animals ", description: "<div>Five teens.</div><div>One hawk.</div>")
      production.posters.create!(image: fixture_file_upload("test_image.png", "image/png"), is_primary: true)

      get tickets_embed_about_path(org: "starsandgarters", event: production.ticket_page_key)
      expect(response).to have_http_status(:ok)
      expect(response.headers["Access-Control-Allow-Origin"]).to eq("*")
      expect(response.headers["Cache-Control"]).to include("no-store")
      body = response.parsed_body
      expect(body).to include("title" => "Improvised Animorphs", "page" => production.ticket_page_key, "tagline" => "Kids who turn into animals")
      expect(body["description"]).to include("Five teens.", "One hawk.")
      expect(body["description_html"]).to include("<div>Five teens.</div>")
      expect(body["poster_url"]).to include("/rails/active_storage/representations/")
      expect(response.body).not_to include("price", "2000", "email")

      production.update!(description: "Six teens now.")
      get tickets_embed_about_path(org: "starsandgarters", event: production.ticket_page_key)
      expect(response.parsed_body["description"]).to eq("Six teens now.")
    end

    it "has nulls for what the production doesn't have" do
      get tickets_embed_about_path(org: "starsandgarters", event: production.ticket_page_key)
      expect(response.parsed_body).to include("tagline" => nil, "description" => nil, "poster_url" => nil)
    end

    it "is not found for a show nobody has announced, one that isn't there, or a box office that isn't open" do
      unannounced = create(:production, organization: org, name: "Secret Show", description: "Not yet.")
      get tickets_embed_about_path(org: "starsandgarters", event: unannounced.ticket_page_key)
      expect(response).to have_http_status(:not_found)
      TicketListing.create!(show: create(:show, production: unannounced, date_and_time: 9.days.from_now), status: "draft")
      get tickets_embed_about_path(org: "starsandgarters", event: unannounced.ticket_page_key)
      expect(response).to have_http_status(:not_found)

      get tickets_embed_about_path(org: "starsandgarters", event: "nothing-here")
      expect(response).to have_http_status(:not_found)
      profile.update!(enabled: false)
      get tickets_embed_about_path(org: "starsandgarters", event: production.ticket_page_key)
      expect(response).to have_http_status(:not_found)
    end
  end

  # One request for a whole website, not two per show (Tim, 2026-11-30).
  describe "what every show says about itself (the box office's .json)" do
    let(:production) { show.production }

    it "lists each announced show as its about.json has it, with the short link codes that lead to it" do
      production.update!(tagline: "Kids who turn into animals", description: "<div>Five teens.</div>")
      production.posters.create!(image: fixture_file_upload("test_image.png", "image/png"), is_primary: true)
      canonical = ShortLink.canonical_for!(production)
      named = ShortLink.create!(target: production, kind: "named", label: "Poster", organization: org)
      named.update!(code: "NEWCODE1")
      gone = ShortLink.create!(target: production, kind: "named", label: "Old flyer", organization: org, archived_at: Time.current)
      other = create(:production, organization: org, name: "Aardvark Hour")
      TicketListing.create!(show: create(:show, production: other, date_and_time: 9.days.from_now), status: "on_sale")
      past = create(:production, organization: org, name: "Zebra Night")
      TicketListing.create!(show: create(:show, production: past, date_and_time: 3.days.ago), status: "on_sale")

      get tickets_embed_about_all_path(org: "starsandgarters")
      expect(response).to have_http_status(:ok)
      expect(response.headers["Access-Control-Allow-Origin"]).to eq("*")
      expect(response.headers["Cache-Control"]).to include("no-store")
      shows = response.parsed_body["shows"]
      expect(shows.pluck("title")).to eq([ "Aardvark Hour", "Improvised Animorphs", "Zebra Night" ])

      get tickets_embed_about_path(org: "starsandgarters", event: production.ticket_page_key)
      one = shows.find { |entry| entry["page"] == production.ticket_page_key }
      expect(one.except("link_codes")).to eq(response.parsed_body)
      expect(one).to include("tagline" => "Kids who turn into animals", "description" => "Five teens.")
      expect(one["poster_url"]).to include("/rails/active_storage/representations/")
      expect(one["link_codes"]).to include(canonical.code, "NEWCODE1", *named.reload.past_codes)
      expect(one["link_codes"]).not_to include(gone.code)
      expect(shows.first).to include("tagline" => nil, "description" => nil, "poster_url" => nil, "link_codes" => [])
      expect(response.body).not_to include("price", "2000", "email")
    end

    # A date's own art and words on the organization's website (Tim,
    # 2026-11-30: Andie changed one date's poster and the site never heard).
    # Each date reads the way it goes by: its own words and art where it has
    # them, else the production's, with own naming which are its own (Tim,
    # 2026-12-01: "whichever one is set at the deepest level").
    it "gives each coming date the words and art it goes by, and says which are its own" do
      travel_to(Time.zone.local(2026, 12, 1, 12)) do
        org.update!(time_zone: "Central Time (US & Canada)")
        # Five days from the real today, until now: a week before Christmas
        # that was after the special one, or on its very day.
        show.update!(date_and_time: 5.days.from_now)
        production.update!(tagline: "Kids who turn into animals", description: "Five teens.")
        special = create(:show, production: production, date_and_time: Time.find_zone("Central Time (US & Canada)").local(2026, 12, 20, 14), secondary_name: "White Christmas")
        special.poster.attach(fixture_file_upload("test_image.png", "image/png"))
        special.update!(tagline: "  Sing along,   loudly ", description: "<div>Snow.</div><div>Songs.</div>")
        own = TicketListing.create!(show: special, status: "on_sale")
        TicketListing.create!(show: create(:show, production: production, date_and_time: 30.days.from_now), status: "draft")
        TicketListing.create!(show: create(:show, production: production, date_and_time: 3.days.ago), status: "on_sale")
        TicketListing.create!(show: create(:show, production: production, date_and_time: 40.days.from_now, canceled: true), status: "on_sale")

        get tickets_embed_about_all_path(org: "starsandgarters")
        dates = response.parsed_body["shows"].sole["dates"]
        expect(dates.pluck("slug")).to eq([ listing.slug, own.slug ])
        expect(dates.first).to include("tagline" => "Kids who turn into animals", "description" => "Five teens.", "poster_url" => nil, "own" => [])
        expect(dates.last).to include("key" => "dec-20", "starts_at" => "2026-12-20T14:00:00-06:00", "title" => "White Christmas",
                                      "tagline" => "Sing along, loudly", "own" => %w[title tagline description poster])
        expect(dates.last["description"]).to include("Snow.", "Songs.")
        expect(dates.last["description_html"]).to include("<div>Snow.</div>")
        expect(dates.last["poster_url"]).to include("/rails/active_storage/representations/")
        expect(response.body).not_to include("price", "2000", "email")

        get tickets_embed_about_path(org: "starsandgarters", event: production.ticket_page_key)
        expect(response.parsed_body["dates"]).to eq(dates)
      end
    end

    it "leaves out a show nobody has announced, and another organization's" do
      unannounced = create(:production, organization: org, name: "Secret Show", description: "Not yet.")
      TicketListing.create!(show: create(:show, production: unannounced, date_and_time: 9.days.from_now), status: "draft")
      elsewhere = create(:production, name: "Somebody Else's Show")
      TicketListing.create!(show: create(:show, production: elsewhere, date_and_time: 9.days.from_now), status: "on_sale")

      get tickets_embed_about_all_path(org: "starsandgarters")
      expect(response.parsed_body["shows"].pluck("title")).to eq([ "Improvised Animorphs" ])
      expect(response.body).not_to include("Secret Show", "Not yet.", "Somebody Else")
    end

    it "is not found for a box office that isn't there or isn't open" do
      get tickets_embed_about_all_path(org: "nobody-here")
      expect(response).to have_http_status(:not_found)
      profile.update!(enabled: false)
      get tickets_embed_about_all_path(org: "starsandgarters")
      expect(response).to have_http_status(:not_found)
    end

    it "leaves the box office page in a frame where it was" do
      get tickets_embed_box_office_path(org: "starsandgarters")
      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("text/html")
    end
  end

  describe "a widget's own page colors" do
    it "is in the script, for the frames, the overlay, and the in-page look" do
      get tickets_embed_script_path
      expect(response.body).to include('COLORS = ["background", "button", "heading", "text"]', '"data-" + name + "-color"', 'name + "_color"',
                                       "--cocoscout-default-card-bg", "--cocoscout-heading")
    end

    it "wears them over the settings' in a frame, and carries them through checkout" do
      profile.update!(page_heading_color: "#222222")
      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, view: "tickets", button_color: "7C1714", background_color: "#fff", text_color: "nope")
      html = response.body
      expect(html).to include("data-page-colors", "--page-button: #7c1714", "--page-heading: #222222", "--page-bg: #ffffff", "--page-text: #4b5563")
      expect(html).to include('name="button_color" value="#7c1714"')
      expect(html).not_to include('name="background_color"', 'name="text_color"')

      post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug),
           params: { quantities: { general.id => 1 }, embed: "1", card: "1", button_color: "#7c1714" }
      order = TicketOrder.last
      expect(response).to redirect_to(tickets_checkout_path(token: order.token, embed: "1", card: "1", button_color: "#7c1714"))
      get tickets_checkout_path(token: order.token, embed: "1", button_color: "#7c1714")
      expect(response.body).to include("data-page-colors", "--page-button: #7c1714")
    end

    it "leaves a standard page untouched when the widget names none, and ignores them outside embed mode" do
      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, view: "full")
      expect(response.body).not_to include("data-page-colors")
      get tickets_event_path(org: "starsandgarters", event: listing.slug, button_color: "7c1714")
      expect(response.body).not_to include("--page-button: #7c1714")
    end
  end

  describe "one date's tickets (data-view=\"tickets\")" do
    it "shows the date's ticket types with no rail, and hands checkout to the page" do
      later = TicketListing.create!(show: create(:show, production: show.production, date_and_time: 12.days.from_now), status: "on_sale")
      later.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60)

      get tickets_embed_event_path(org: "starsandgarters", event: show.production.ticket_page_key, date: later.slug, view: "tickets")
      html = response.body
      expect(html).to include("General", 'name="card"', ">Checkout<", later.show.date_and_time.strftime("%A, %B %-d"), "data-one-date-heading")
      expect(html).not_to include('data-controller="ticket-rail"', "Continue to checkout", "Improvised Animorphs</div>")
      expect(html).to include("+$").or include("incl. $")

      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, view: "tickets", label: "Get seats", heading: "")
      expect(response.body).to include(">Get seats<")
      expect(response.body).not_to include("data-one-date-heading")
    end
  end

  describe "the checkout sheet (what a ticket button opens over the page)" do
    let!(:later) do
      TicketListing.create!(show: create(:show, production: show.production, date_and_time: 12.days.from_now), status: "on_sale").tap do |l|
        l.ticket_tiers.create!(name: "Balcony", price_cents: 2_500, quantity: 40)
      end
    end
    let(:dark) { { background_color: "171717", button_color: "ffffff", heading_color: "ffffff", text_color: "a3a3a3" } }

    it "is in the script: the panel in the page's colors, a bottom sheet on a phone, and closing from inside" do
      get tickets_embed_script_path
      expect(response.body).to include('searchParams.set("sheet", "1")', ".cocoscout-sheet{", "max-width:440px", "@media (max-width:640px)",
                                       ".cocoscout-close{", "cocoscout:sheet", "cocoscout:close", "flex:none")
      expect(response.body).not_to include("background:#fff;border-radius:16px;padding:16px")
      expect(response.body).to include('iframe.setAttribute("scrolling", "no")')
    end

    it "is one date's tile and its tickets, with no show name, poster, or other dates" do
      get tickets_embed_event_path(org: "starsandgarters", event: show.production.ticket_page_key, date: later.slug, sheet: "1", **dark)
      html = response.body
      starts = later.show.date_and_time
      expect(html).to include("data-sheet-top", "data-only-date", starts.strftime("%A, %B %-d"),
                              "Balcony", ">Checkout<", "data-flat-picker", 'name="sheet" value="1"')
      expect(html).to include('data-sheet="dark"', "--page-bg: #171717", "--sheet-link: #ffffff", "cocoscout:sheet",
                              "html, body { overflow: hidden; }", 'href="https://cocoscout.com/"')
      expect(html).not_to include('data-controller="ticket-rail"', "data-chosen-date", 'name="card"', "Continue to checkout", "<img", "data-sheet-heading",
                                  "#{starts.strftime('%a, %b %-d')} · ")
    end

    it "is the rail of dates over the tickets for the whole show, and choosing a date keeps the rail" do
      get tickets_embed_event_path(org: "starsandgarters", event: show.production.ticket_page_key, sheet: "1")
      html = response.body
      expect(html).to include('data-controller="ticket-rail"', "data-chosen-date", "data-sheet-top", "General", 'data-sheet="light"')
      expect(html).to include(CGI.escapeHTML(tickets_embed_event_path(org: "starsandgarters", event: show.production.ticket_page_key, date: later.slug, rail: "1", sheet: "1")))

      get tickets_embed_event_path(org: "starsandgarters", event: show.production.ticket_page_key, date: later.slug, rail: "1", sheet: "1")
      expect(response.body).to include('data-controller="ticket-rail"', "Balcony")
    end

    it "wears the standard colors when nobody set any, and only in embed mode" do
      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, sheet: "1")
      expect(response.body).to include("data-page-colors", 'data-sheet="light"', "--page-bg: #ffffff", "--sheet-link: #ec4899")
      get tickets_event_path(org: "starsandgarters", event: listing.slug, sheet: "1")
      expect(response.body).not_to include("data-sheet")
    end

    it "holds the seats and goes on to buyer details and payment in the sheet, in its colors, with no poster or room" do
      post tickets_start_checkout_path(org: "starsandgarters", event: later.slug), params: { quantities: { later.ticket_tiers.first.id => 2 }, embed: "1", sheet: "1", **dark }
      order = TicketOrder.last
      expect(response).to redirect_to(tickets_checkout_path(token: order.token, embed: "1", sheet: "1", **dark.transform_values { |hex| "##{hex}" }))

      follow_redirect!
      html = response.body
      expect(html).to include('data-sheet="dark"', "Your details", "Change tickets", "&quot;theme&quot;:&quot;night&quot;", "&quot;colorText&quot;:&quot;#ffffff&quot;")
      # Change tickets goes back to the sheet's tickets, colors and all.
      expect(html).to include(CGI.escapeHTML(tickets_event_path(org: "starsandgarters", event: later.slug, **dark.transform_values { |hex| "##{hex}" }, embed: "1", sheet: "1")))
      expect(html).not_to include("coustard-regular\">Checkout", "<img")
    end
  end

  describe "the short link in the link view" do
    it "keeps embed mode and the code through the redirect, framed" do
      link = ShortLink.canonical_for!(show.production)
      # The short link's own address takes "code", so a discount code rides as promo.
      get short_link_path(code: link.code, date: ShortLink.date_suffix(show)), params: { embed: "1", promo: "SKETCH5", button_color: "7c1714", sheet: "1" }
      expect(response).to have_http_status(:found)
      location = URI.parse(response.location)
      expect(location.path).to eq(tickets_event_path(org: "starsandgarters", event: show.production.ticket_page_key))
      expect(Rack::Utils.parse_query(location.query)).to include("embed" => "1", "code" => "SKETCH5", "date" => ShortLink.date_suffix(show), "button_color" => "7c1714",
                                                                 "sheet" => "1")
      expect(response.headers["X-Frame-Options"]).to be_nil
      expect(response.headers["Content-Security-Policy"]).to eq("frame-ancestors *")

      get short_link_path(code: link.code)
      expect(response.location).not_to include("embed")
      expect(response.headers["X-Frame-Options"]).to eq("SAMEORIGIN")
    end
  end

  describe "the full picker (data-view=\"full\", once \"card\")" do
    it "is the same picker by either name" do
      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, view: "full")
      expect(response.body).to include("data-only-date", "Continue to checkout", 'name="card"')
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
      expect(response.body).to include("data-chosen-date", later.show.date_and_time.strftime("%A, %B %-d"), 'name="card"')

      later.update!(status: "draft")
      get tickets_embed_event_path(org: "starsandgarters", event: listing.slug, view: "card")
      expect(response.body).to include("data-only-date")
      expect(response.body).not_to include('data-controller="ticket-rail"', "only date")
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
    expect(response.body).not_to include("data-ticket-qr")

    # In the checkout sheet, dark or not, each ticket's code keeps its own white for the door's scanner.
    get tickets_order_path(token: order.token, embed: "1", sheet: "1", background_color: "171717")
    expect(response.body).to include('data-sheet="dark"', "cocoscout:paid")
    expect(response.body.scan('style="background: #ffffff" data-ticket-qr').size).to eq(2)
  end
end
