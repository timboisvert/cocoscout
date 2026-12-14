# frozen_string_literal: true

require "rails_helper"

# The public box office at /t: a theater's shows, a show's page with all-in
# prices, checkout with no sign-in, and the buyer's tickets at a private link.
RSpec.describe "Public ticketing", type: :request do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Improvised Animorphs", description: "Every scene turns into an animal.") }
  let(:show) { create(:show, production: production, date_and_time: 5.days.from_now.change(hour: 19, min: 30)) }
  let!(:listing) { TicketListing.create!(show: show, status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 60) }

  def event_path
    tickets_event_path(org: "starsandgarters", event: listing.slug)
  end

  def buy(count = 2, code: nil)
    post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug),
         params: { quantities: { general.id => count }, code: code }
    TicketOrder.order(:id).last
  end

  # Search Console, 2026-10-22: the same pages listed under cocoscout.com and
  # www as duplicates. (It also asked for a performer, and the production's
  # own name went in as a performing group, which was wrong: there is none
  # until an organization can name who's billed, with 1.7.)
  it "names each date's page as its one address, with no performer made up for its Event" do
    get event_path
    canonicals = response.body.scan(/<link rel="canonical" href="([^"]+)"/).flatten
    expect(canonicals).to eq([ "http://www.example.com#{event_path}" ])
    expect(response.body).to include('"@type":"Event"')
    expect(response.body).not_to include('"performer"')

    get tickets_event_path(org: "starsandgarters", event: production.public_key, date: show.date_and_time.to_date.iso8601)
    expect(response.body.scan(/<link rel="canonical" href="([^"]+)"/).flatten).to eq([ "http://www.example.com#{event_path}" ])

    get root_path
    expect(response.body.scan(/<link rel="canonical" href="([^"]+)"/).flatten).to eq([ "http://www.example.com/" ])
  end

  # A show renamed (Of Santa and Satan became The Holly Problem; Tim,
  # 2026-11-09): links already out there keep working.
  it "sends a production's old address on to its new one, query and all" do
    old_key = production.public_key
    expect(production.update_public_key("thehollyproblem")).to be(true)

    get tickets_event_path(org: "starsandgarters", event: old_key, date: "dec-5")
    expect(response).to have_http_status(:moved_permanently)
    expect(response).to redirect_to(tickets_event_path(org: "starsandgarters", event: "thehollyproblem", date: "dec-5"))

    get tickets_event_path(org: "starsandgarters", event: "thehollyproblem")
    expect(response).to have_http_status(:ok)
    get tickets_event_path(org: "starsandgarters", event: "never-was")
    expect(response).to have_http_status(:not_found)
  end

  it "serves a ticket page at the address ticketing gives it, and sends the production's and its earlier ones there" do
    public_key = production.public_key
    setup = ProductionTicketing.create!(production: production, page_key: "holly")
    get tickets_event_path(org: "starsandgarters", event: "holly")
    expect(response).to have_http_status(:ok)
    # The code box goes back to this address and this date (the date rides
    # as a field: a GET form drops its address's query).
    code_form = Nokogiri::HTML(response.body).at_css("form[data-keep-cart='submit']")
    expect(code_form["action"]).to eq(tickets_event_path(org: "starsandgarters", event: "holly"))
    expect(code_form.at_css("input[name='date']")["value"]).to eq(listing.slug)
    get tickets_box_office_path(org: "starsandgarters")
    expect(response.body).not_to include(tickets_event_path(org: "starsandgarters", event: public_key))

    get tickets_event_path(org: "starsandgarters", event: public_key, date: "dec-5")
    expect(response).to redirect_to(tickets_event_path(org: "starsandgarters", event: "holly", date: "dec-5"))

    setup.update!(page_key: "thehollyproblem")
    get tickets_event_path(org: "starsandgarters", event: "holly")
    expect(response).to redirect_to(tickets_event_path(org: "starsandgarters", event: "thehollyproblem"))

    # Back to the production's own: both earlier addresses land on it.
    setup.update!(page_key: nil)
    get tickets_event_path(org: "starsandgarters", event: "thehollyproblem")
    expect(response).to redirect_to(tickets_event_path(org: "starsandgarters", event: public_key))
    get tickets_event_path(org: "starsandgarters", event: public_key)
    expect(response).to have_http_status(:ok)
  end

  # Andy opened the show's sales link after curtain and found sales closed
  # (Tim, 2026-10-16): someone who works this door is sent to it instead.
  describe "for someone who works the door" do
    let(:password) { "Password123!" }

    def sign_in(user)
      post handle_signin_path, params: { email_address: user.email_address, password: password }
    end

    it "says Work the door at the top while the door is open, on the date's page and the production's" do
      staff = create(:user, password: password)
      org.ticketing_access_grants.create!(user: staff, access_level: "box_office")
      sign_in(staff)

      travel_to(show.date_and_time + 20.minutes) do
        get event_path
        expect(response.body).to include("Work the door", door_path(listing), "Started 7:30 PM")
        get tickets_event_path(org: "starsandgarters", event: production.public_key)
        expect(response.body).to include(door_path(listing))
        get event_path, params: { embed: "1" }
        expect(response.body).not_to include(door_path(listing))
      end

      travel_to(show.date_and_time - 3.days) do
        get event_path
        expect(response.body).not_to include(door_path(listing))
      end
    end

    it "never shows it to buyers, signed in or not" do
      travel_to(show.date_and_time + 20.minutes) do
        get event_path
        expect(response.body).not_to include(door_path(listing))

        sign_in(create(:user, password: password))
        get event_path
        expect(response.body).not_to include(door_path(listing), "Work the door")
      end
    end
  end

  describe "the box office" do
    it "lists what's on sale, with the lowest all-in price" do
      draft = TicketListing.create!(show: create(:show, production: production, date_and_time: 6.days.from_now))
      get tickets_box_office_path(org: "starsandgarters")

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Stars &amp; Garters").and include("From $21.42").and include(event_path)
      expect(response.body).not_to include(draft.slug)
    end

    # The page's two layouts (Tim, 2026-10-18), chosen in Ticketing settings →
    # Box office page, under a hero with a welcome line and the venue.
    it "leads with the coming dates by day, with one Show filter in place of a chip per production" do
      other = create(:production, organization: org, name: "Carded")
      TicketListing.create!(show: create(:show, production: other, date_and_time: 2.days.from_now.change(hour: 21)), status: "on_sale")
      profile.update!(welcome_line: "Chicago's home for the strange")
      get tickets_box_office_path(org: "starsandgarters")
      html = response.body.gsub(/\s+/, " ")
      expect(html).to include("Chicago&#39;s home for the strange", "All upcoming shows", 'name="production"', ">Carded<", show.location.name,
                              show.date_and_time.to_date.strftime("%A, %B %-d"), event_path)
      expect(html).to include("This week").or include("Coming up")
      expect(html).not_to include(">Everything<")

      get tickets_box_office_path(org: "starsandgarters", production: other.public_key)
      expect(response.body).to include("Carded")
      expect(response.body).not_to include(event_path)

      profile.update!(show_address: false)
      get tickets_box_office_path(org: "starsandgarters")
      expect(response.body).not_to include("Directions")
    end

    it "is a poster wall when the organization chooses one" do
      profile.update!(box_office_layout: "posters")
      get tickets_box_office_path(org: "starsandgarters")
      html = response.body.gsub(/\s+/, " ")
      expect(html).to include("All shows", "Improvised Animorphs", "Next:", tickets_event_path(org: "starsandgarters", event: production.public_key), "from $21.42")
      expect(html).not_to include("All upcoming shows")
    end

    it "stays hidden until ticketing is switched on, except for a superadmin's preview" do
      profile.update!(enabled: false)
      get tickets_box_office_path(org: "starsandgarters")
      expect(response).to have_http_status(:not_found)

      admin = create(:user, email_address: "boisvert@gmail.com", password: "Password123!")
      post handle_signin_path, params: { email_address: admin.email_address, password: "Password123!" }
      get tickets_box_office_path(org: "starsandgarters")
      expect(response.body).to include("Preview — not public yet")
    end

    # The production's page is where most people buy: pick a date, then that
    # date's tickets, on one page (R3-C).
    it "has a page for each production's dates, at its public key, never its id" do
      later = create(:show, production: production, date_and_time: 12.days.from_now.change(hour: 19, min: 30))
      later_listing = TicketListing.create!(show: later, status: "on_sale")
      later_listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 1)
      create(:ticket, ticket_order: create(:ticket_order, ticket_listing: later_listing, status: "paid", expires_at: nil),
                      ticket_tier: later_listing.ticket_tiers.first)

      # No date in the link, many dates: the next date on sale is chosen, and
      # its tickets follow the picker (Tim, 2026-11-28). A sold-out date is
      # in the picker, struck through, but isn't a link.
      get tickets_event_path(org: "starsandgarters", event: production.public_key)
      page = response.body
      expect(page).to include("Every scene turns into an animal.", 'aria-label="Choose a date"', "Sold out", "data-chosen-date",
                              show.date_and_time.strftime("%A, %B %-d"), show.date_and_time.strftime("%-l:%M %p"), "Continue to checkout",
                              %(href="/tickets/starsandgarters/#{production.public_key}?date=#{listing.slug}"))
      expect(page).not_to include(%(href="/tickets/starsandgarters/#{production.public_key}?date=#{later_listing.slug}"),
                                  "Select a date", "Change date")
      expect(production.public_key).to be_present

      # A date in the link: that date is chosen, its tickets follow.
      get tickets_event_path(org: "starsandgarters", event: production.public_key, date: show.date_and_time.to_date.iso8601)
      page = response.body
      expect(page).to include("data-chosen-date", show.date_and_time.strftime("%A, %B %-d"),
                              "Continue to checkout", %(name="quantities[#{general.id}]"))
      # The chosen date is the date tile, in full words, with no count of the run's dates (Tim, 2026-11-28).
      expect(page).not_to include(show.date_and_time.strftime("%a, %b %-d · %-l:%M %p"), "in this run", "only date")

      # A sold-out date's own link still opens it, chosen, and says so.
      get tickets_event_path(org: "starsandgarters", event: production.public_key, date: later.date_and_time.to_date.iso8601)
      expect(response.body).to include(later.date_and_time.strftime("%A, %B %-d"), "Sold out")
      expect(response.body).not_to include("Continue to checkout")

      # A date's own link is the same page with that date chosen (Tim,
      # 2026-10-18), never a second layout with an Other dates link.
      get event_path
      expect(response.body).to include("data-chosen-date", "Continue to checkout", 'aria-label="Choose a date"')
      expect(response.body).not_to include("Other dates", "/p/#{production.id}")

      get tickets_event_path(org: "starsandgarters", event: production.id.to_s)
      expect(response).to have_http_status(:not_found)

      # One date needs no picking: the date in a tile, then the tickets.
      later_listing.update!(status: "draft")
      get tickets_event_path(org: "starsandgarters", event: production.public_key)
      page = response.body
      expect(page).to include("data-only-date", show.date_and_time.strftime("%A, %B %-d"), "Continue to checkout")
      expect(page).not_to include("Choose a date", "data-chosen-date", "only date")
    end

    # Tim, 2026-11-28 (https://claude.ai/artifact/2SqEUain4GT5uXftN384wQ): the
    # rail, a tile for one date. Since 2026-11-30 the rail at every width; the
    # month calendar the page had at desktop width is gone.
    describe "choosing a date" do
      def add_date(at, seats: 60)
        added = TicketListing.create!(show: create(:show, production: production, date_and_time: at), status: "on_sale")
        added.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: seats)
        added
      end

      # The page shows the rail or the chosen date's tile, never both (Tim,
      # 2026-11-30). No date in the link and two dates within two weeks: the
      # rail. Otherwise, or with a date in the link: the tile, whose "Select
      # a different show" opens the rail. The row of days has arrows, never a
      # scrollbar.
      it "opens on the rail only with no date in the link and two dates in the next two weeks, else on the tile with Select a different show" do
        later = add_date(show.date_and_time + 40.days)
        rail_hidden = ->(html) { html.include?(%(data-ticket-date-change-target="rail" hidden)) }
        tile_hidden = ->(html) { html.include?(%(data-ticket-date-change-target="tile" hidden)) }

        # One date in the next two weeks: it is chosen, shown as the tile.
        get tickets_event_path(org: "starsandgarters", event: production.public_key)
        html = response.body
        expect([ rail_hidden.call(html), tile_hidden.call(html) ]).to eq([ true, false ])
        expect(html).to include("Select a different show", "Keep #{show.date_and_time.strftime('%A, %B %-d')}", 'data-controller="ticket-date-change"')
        expect(html).to include('data-ticket-rail-target="back"', 'data-ticket-rail-target="forward"', "[scrollbar-width:none]")
        expect(html).not_to include("[scrollbar-width:thin]")

        # A second date within two weeks: the rail, with nothing to go back to.
        add_date(show.date_and_time + 1.day)
        get tickets_event_path(org: "starsandgarters", event: production.public_key)
        html = response.body
        expect([ rail_hidden.call(html), tile_hidden.call(html) ]).to eq([ false, true ])
        expect(html).not_to include(">Keep ")

        # A date in the link: always the tile.
        get tickets_event_path(org: "starsandgarters", event: production.public_key, date: later.slug)
        html = response.body
        expect([ rail_hidden.call(html), tile_hidden.call(html) ]).to eq([ true, false ])
        expect(html).to include("Select a different show", "Keep #{later.show.date_and_time.strftime('%A, %B %-d')}")
      end

      it "renders the rail at every width, with no calendar, and months that always say shows" do
        add_date(show.date_and_time + 1.day)
        add_date(show.date_and_time + 1.day + 3.hours)
        add_date(show.date_and_time + 40.days)

        get tickets_event_path(org: "starsandgarters", event: production.public_key)
        html = response.body
        expect(html).to include(%(<div data-date-layout="rail" data-ticket-date-change-target="rail"), 'data-controller="ticket-rail"')
        expect(html).not_to include('data-date-layout="calendar"', 'data-controller="ticket-calendar"', "sm:hidden", "data-next-dates", "Next:")
        # Every month's count carries the word; never a bare number.
        counts = html.scan(/data-ticket-rail-target="count" data-count="(\d+)">([^<]+)</)
        expect(counts).not_to be_empty
        counts.each { |n, label| expect(label).to eq(n == "1" ? "1 show" : "#{n} shows") }
        expect(counts.sum { |n, _| n.to_i }).to eq(4)
        # On the rail, a day with one time is one link, the whole tile; a day
        # with two has a link per time and the tile itself isn't one.
        tiles = html.scan(/<(a|div)\b[^>]*data-ticket-rail-target="tile"[^>]*>/).flatten
        expect(tiles.count("a")).to eq(2)
        expect(tiles.count("div")).to eq(1)
        expect(html).to match(/<a\b[^>]*data-ticket-rail-target="tile"[^>]*href="[^"]*date=#{listing.slug}"/)
      end

      it "offers weekday chips only for a long run on more than one weekday" do
        first = show.date_and_time
        31.times { |i| add_date(first + (i + 1).days) }

        get tickets_event_path(org: "starsandgarters", event: production.public_key)
        expect(response.body).to include("data-weekday-filters", "Only:", ">Sats<")
      end

      it "puts a few-left warning and sold out on the time itself" do
        few = add_date(show.date_and_time + 2.days, seats: 3)
        gone = add_date(show.date_and_time + 3.days, seats: 1)
        create(:ticket, ticket_order: create(:ticket_order, ticket_listing: gone, status: "paid", expires_at: nil), ticket_tier: gone.ticket_tiers.first)

        get tickets_event_path(org: "starsandgarters", event: production.public_key)
        html = response.body
        expect(html).to include("3 left", "text-amber-700", 'aria-disabled="true"', "line-through")
        expect(html).to include(%(href="/tickets/starsandgarters/#{production.public_key}?date=#{few.slug}"))
        expect(html).not_to include(%(href="/tickets/starsandgarters/#{production.public_key}?date=#{gone.slug}"))
      end
    end

    it "says a date's own description and notes on its page (Tim, 2026-10-08)" do
      later = create(:show, production: production, date_and_time: 12.days.from_now.change(hour: 19, min: 30))
      later.update!(description: "Our Halloween special, in costume.")
      later_listing = TicketListing.create!(show: later, status: "on_sale", door_note: "Doors at 7")
      later_listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 10)

      get tickets_event_path(org: "starsandgarters", event: production.public_key, date: later_listing.slug)
      expect(response.body).to include("Our Halloween special, in costume.", "Doors at 7")
      expect(response.body).not_to include("Every scene turns into an animal.")

      # The next date has none of its own, so it says the production's.
      get tickets_event_path(org: "starsandgarters", event: production.public_key)
      expect(response.body).to include("Every scene turns into an animal.")
      expect(response.body).not_to include("Our Halloween special", "Doors at 7")
    end

    it "leads with a date's own title, the production's name under the place" do
      later = create(:show, production: production, date_and_time: 12.days.from_now.change(hour: 19, min: 30))
      later_listing = TicketListing.create!(show: later, status: "on_sale", title: "Twilight: Breaking Dawn Part 2")
      later_listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 10)

      get tickets_event_path(org: "starsandgarters", event: production.public_key, date: later_listing.slug)
      expect(response.body).to include(%(coustard-regular text-gray-900">Twilight: Breaking Dawn Part 2</h1>),
                                       %(<p class="page-text text-sm text-gray-600">Improvised Animorphs</p>),
                                       "<title>Twilight: Breaking Dawn Part 2 · Stars &amp; Garters</title>")

      get tickets_event_path(org: "starsandgarters", event: production.public_key)
      expect(response.body).to include(%(coustard-regular text-gray-900">Improvised Animorphs</h1>))
      expect(response.body).not_to include("Twilight")
    end
  end

  describe "a show's page" do
    it "prices every ticket all-in and tells search engines about the show" do
      get event_path
      expect(response.body).to include("$21.42").and include("incl. fees")
      expect(response.body).to include('"@type":"Event"').and include('"price":"21.42"')
    end

    # Search Console, 2026-10-27: Events missing a description, and offers
    # missing validFrom.
    it "gives search engines a description and when each ticket went on sale, even with none written" do
      [ listing.show, listing.production_ticketing, production ].compact.each { |r| r.update!(description: "") }
      get event_path
      data = JSON.parse(response.body[%r{<script type="application/ld\+json">(.*?)</script>}m, 1])
      expect(data["description"]).to start_with(data["name"])
      expect(data["offers"]).to all(include("validFrom" => listing.created_at.iso8601))
    end

    it "shows a hidden tier only with its code" do
      listing.ticket_tiers.create!(name: "Industry", price_cents: 1_000, hidden: true, unlock_code: "INDUSTRY")
      get event_path
      expect(response.body).not_to include("Industry")

      get event_path, params: { code: "industry" }
      expect(response.body).to include("Industry", "Your code <span class=\"font-medium uppercase\">INDUSTRY</span> is applied")
    end

    # A code is checked the moment it's entered, not at checkout: one for
    # another production, or a made-up one, says so and isn't applied.
    it "refuses a code that doesn't work for this show as soon as it's entered" do
      other = create(:production, organization: org, name: "Something Else")
      org.ticket_discount_codes.create!(production: other, code: "ELSEWHERE", kind: "percent", percent: 10)
      org.ticket_discount_codes.create!(production: production, code: "FRIENDS", kind: "percent", percent: 10)

      get event_path, params: { code: "elsewhere" }
      expect(response.body).to include("That code doesn&#39;t work for this show.")
      expect(response.body).not_to include("is applied")
      expect(response.body).not_to include('name="code" id="code" value="ELSEWHERE"')

      # A discount shows right there, not only at checkout (Tim, 2026-11-24).
      get event_path, params: { code: "friends" }
      expect(response.body).to include("Your code FRIENDS takes 10% off.")
      expect(response.body).not_to include("doesn&#39;t work", "is applied at checkout")
    end

    # "Only N left" from 5 unless the production says otherwise, and a date
    # can say otherwise again.
    it "says Only N left from the threshold the theater set" do
      general.update!(quantity: 8)
      get event_path
      expect(response.body).not_to include("Only 8 left")

      setup = ProductionTicketing.for(production)
      setup.update!(low_stock_threshold: 10)
      get event_path
      expect(response.body).to include("Only 8 left")

      TicketListing.find(listing.id).update!(low_stock_threshold: 3)
      get event_path
      expect(response.body).not_to include("Only 8 left")
    end

    it "says so when it's sold out, or not on sale" do
      listing.update!(status: "paused")
      get event_path
      expect(response.body).to include("Not on sale right now")
      expect(response.body).not_to include("Get tickets")
    end
  end

  describe "buying" do
    it "holds the seats and opens checkout with every cent named" do
      order = buy(2)
      expect(response).to redirect_to(tickets_checkout_path(token: order.token))

      follow_redirect!
      expect(response.body).to include("2 × General", ">Fees<", "$2.53", "Pay $42.53", "Change tickets")
    end

    # Courses pay on Stripe's page and need only the secret key; this page
    # needs the publishable key too. When it's missing, a buyer sees the JS's
    # plain line, and whoever can fix it sees the reason.
    it "tells a superadmin, not a buyer, when the publishable key isn't set" do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with("STRIPE_PUBLISHABLE_KEY").and_return(nil)
      allow(Rails.application.credentials).to receive(:dig).and_call_original
      allow(Rails.application.credentials).to receive(:dig).with(:stripe, :publishable_key).and_return(nil)
      allow(Rails.env).to receive(:development?).and_return(false)

      order = buy(1)
      get tickets_checkout_path(token: order.token)
      expect(response.body).not_to include("publishable key isn't set")

      admin = create(:user, email_address: "boisvert@gmail.com", password: "Password123!")
      post handle_signin_path, params: { email_address: admin.email_address, password: "Password123!" }
      get tickets_checkout_path(token: order.token)
      expect(response.body).to include("publishable key isn't set", "STRIPE_PUBLISHABLE_KEY", "docs/dev_setup_stripe.md")
    end

    it "keeps the hold when the buyer goes back: the page can ask about it, and the same tickets reuse it" do
      order = buy(2)
      get tickets_checkout_hold_path(token: order.token)
      expect(response.parsed_body).to include("holding" => true, "listing_id" => listing.id, "quantities" => { general.id.to_s => 2 })

      get event_path
      expect(response.body).to include('data-ticket-picker-target="holdInput"', %(data-tier-id="#{general.id}"),
                                       tickets_checkout_hold_path(token: "TOKEN"))

      post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug),
           params: { quantities: { general.id => 2 }, hold: order.token }
      expect(response).to redirect_to(tickets_checkout_path(token: order.token))
      expect(TicketOrder.count).to eq(1)

      order.update!(expires_at: 1.minute.ago)
      get tickets_checkout_hold_path(token: order.token)
      expect(response.parsed_body).to include("holding" => false, "quantities" => {})
    end

    it "sends a buyer back to the page with a reason when it can't" do
      post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug), params: { quantities: { general.id => 0 } }
      expect(response).to redirect_to(event_path)
      expect(flash[:alert]).to eq("Pick at least one ticket.")
    end

    it "creates the PaymentIntent only once the buyer's details are in, and reuses it" do
      order = buy(2)
      intent = Stripe::PaymentIntent.construct_from(id: "pi_123", client_secret: "pi_123_secret", amount: 4_253, status: "requires_payment_method")
      allow(Stripe::PaymentIntent).to receive(:create).and_return(intent)
      allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(intent)

      travel 5.seconds do
        post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "", buyer_email: "nope" }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
        expect(Stripe::PaymentIntent).not_to have_received(:create)

        post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Avery Buyer", buyer_email: "Avery@Example.com" }, as: :json
        expect(response.parsed_body).to eq("client_secret" => "pi_123_secret")
        expect(Stripe::PaymentIntent).to have_received(:create).with(
          hash_including(amount: 4_253, currency: "usd",
                         metadata: hash_including(type: "ticket_purchase", ticket_purchase_id: order.ticket_purchase_id, ticket_order_id: order.id),
                         # The buyer's statement reads "COCOSCOUT* STARS GARTE".
                         statement_descriptor_suffix: "STARS GARTE"),
          hash_including(:idempotency_key)
        )
        expect(order.reload.attributes.slice("buyer_name", "buyer_email", "stripe_payment_intent_id"))
          .to eq("buyer_name" => "Avery Buyer", "buyer_email" => "avery@example.com", "stripe_payment_intent_id" => "pi_123")
        expect(order.ticket_purchase.stripe_payment_intent_id).to eq("pi_123")

        post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Avery Buyer", buyer_email: "avery@example.com" }, as: :json
        expect(Stripe::PaymentIntent).to have_received(:create).once
      end
    end

    it "turns away scripts: a filled-in honeypot, or paying faster than a person could" do
      allow(Stripe::PaymentIntent).to receive(:create)

      post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug),
           params: { quantities: { general.id => 2 }, website: "http://spam.example" }
      expect(response).to redirect_to(tickets_event_path(org: "starsandgarters", event: listing.slug))
      expect(TicketOrder.count).to eq(0)

      order = buy(1)
      post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Avery", buyer_email: "avery@example.com" }, as: :json
      expect(response).to have_http_status(:unprocessable_content)
      travel 5.seconds do
        post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Avery", buyer_email: "avery@example.com", website: "x" }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
      end
      expect(Stripe::PaymentIntent).not_to have_received(:create)
      expect(order.reload.buyer_email).to be_nil
    end

    it "settles when the buyer comes back from Stripe, and shows their tickets" do
      order = buy(1)
      order.update!(buyer_name: "Avery Buyer", buyer_email: "avery@example.com", stripe_payment_intent_id: "pi_123")
      allow(Stripe::PaymentIntent).to receive(:retrieve)
        .and_return(Stripe::PaymentIntent.construct_from(id: "pi_123", status: "succeeded", latest_charge: "ch_1", amount: 2_142))

      get tickets_checkout_done_path(token: order.token)
      expect(response).to redirect_to(tickets_order_path(token: order.token))
      expect(order.reload.status).to eq("paid")

      follow_redirect!
      expect(response.body).to include("You're going!").and include("<svg").and include("Add to calendar")
    end

    it "finishes a free order without Stripe" do
      free = listing.ticket_tiers.create!(name: "Comp", price_cents: 0)
      post tickets_start_checkout_path(org: "starsandgarters", event: listing.slug), params: { quantities: { free.id => 1 } }
      order = TicketOrder.last
      allow(Stripe::PaymentIntent).to receive(:create)

      travel 5.seconds do
        post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Avery", buyer_email: "avery@example.com" }, as: :json
      end
      expect(response.parsed_body).to eq("redirect" => tickets_order_path(token: order.token))
      expect(order.reload.status).to eq("paid")
      expect(Stripe::PaymentIntent).not_to have_received(:create)
    end

    it "turns away a checkout whose hold ran out" do
      order = buy(1)
      travel 11.minutes do
        get tickets_checkout_path(token: order.token)
        expect(response.body).to include("Your hold on these seats ran out")

        post tickets_checkout_pay_path(token: order.token), params: { buyer_name: "Avery", buyer_email: "avery@example.com" }, as: :json
        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  describe "choosing tickets (layout A)" do
    it "lists each ticket type with steppers that carry its price, tax and limit" do
      TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      page = response.body
      expect(page).to include('data-controller="ticket-picker"', 'data-ticket-picker-fee-mode-value="buyer"',
                              'data-ticket-picker-tax-label-value="Sales tax 10.25%"', 'data-ticket-picker-target="breakdown"',
                              "data-price=\"2000\"", "data-tax=\"205\"", "name=\"quantities[#{general.id}]\"",
                              "One more General", "Continue to checkout")
      expect(page).not_to include("<select")
    end

    # Tim (2026-11-11): a box office shows prices all in, or the ticket's
    # own price with what's added named beside it: taxes and fees, and only
    # the ones a buyer really pays. The all-in price is a tap away.
    it "shows the ticket's own price plus what's added when the box office says so" do
      panel = ->(body) { body[%r{<details class="mt-0.5">.*?</details>}m].to_s.gsub(/\s+/, " ") }
      # The words beside each ticket's price.
      notes = ->(body) { body.scan(%r{<span class="text-xs font-normal text-gray-600">(.*?)</span>}m).flatten.map(&:strip) }
      TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
      profile.update!(price_display: "base")

      # Buyers pay the fees, and tax is added.
      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      expect(response.body).to include("$20.00")
      expect(notes.call(response.body)).to eq([ "+ taxes &amp; fees" ])
      expect(panel.call(response.body)).to include("<dt>Fees</dt>", "<dt>Sales tax</dt>", "One ticket, with taxes &amp; fees", "$23.53")

      get tickets_box_office_path(org: "starsandgarters")
      expect(response.body).to include("$20.00 + taxes &amp; fees")

      # The organization absorbs the fees: fees are never mentioned.
      listing.update!(fee_mode: "org")
      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      expect(notes.call(response.body)).to eq([ "+ tax" ])
      expect(panel.call(response.body)).to include("One ticket, with tax", "$22.05")

      # Tax inside the price was never added: nothing on top at all.
      TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "included")
      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      expect(notes.call(response.body)).to eq([ "incl. tax" ])

      # No tax, buyers pay the fees: only the fees are named.
      TicketTaxSetting.save!(org, name: "", percent: "", mode: "added")
      listing.update!(fee_mode: "buyer")
      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      expect(notes.call(response.body)).to eq([ "+ fees" ])
      expect(panel.call(response.body)).to include("One ticket, with fees", "$21.42")
    end

    # Tim (2026-10-01): the price on each ticket is what one really costs —
    # fees and tax in — so the total never jumps above it.
    # And a tap on the price opens what it's made of (Tim, 2026-10-02),
    # with no footer repeating it.
    it "shows each ticket's real price, fees and tax in, and what it's made of on a tap" do
      panel = ->(body) { body[%r{<details class="mt-0.5">.*?</details>}m].to_s.gsub(/\s+/, " ") }

      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      expect(response.body).to include("$21.42", "incl. fees")
      expect(panel.call(response.body)).to include("<dt>Ticket</dt>", "$20.00", "<dt>Fees</dt>", "$1.42", "<dt>One ticket</dt>")
      expect(response.body).not_to include("Prices include")

      TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      expect(response.body).to include("$23.53", "incl. taxes &amp; fees")
      expect(panel.call(response.body)).to include("$20.00", "<dt>Fees</dt>", "$1.48", "<dt>Sales tax</dt>", "$2.05", "$23.53")

      listing.update!(fee_mode: "org")
      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      expect(response.body).to include("$22.05", "incl. tax")
      expect(panel.call(response.body)).to include("$20.00", "<dt>Sales tax</dt>", "$2.05")
      expect(panel.call(response.body)).not_to include("Fees")

      TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "included")
      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      expect(response.body).to include("$20.00", "incl. tax")
      expect(panel.call(response.body)).to include("$18.14", "<dt>Sales tax</dt>", "$1.86", "$20.00")

      TicketTaxSetting.save!(org, name: "", percent: "", mode: "added")
      get tickets_event_path(org: "starsandgarters", event: listing.slug)
      expect(panel.call(response.body)).to be_empty
    end
  end

  describe "the payment webhook" do
    it "settles the order Stripe says was paid" do
      order = buy(1)
      order.update!(buyer_email: "avery@example.com", stripe_payment_intent_id: "pi_hook")
      intent = Stripe::PaymentIntent.construct_from(id: "pi_hook", latest_charge: "ch_hook", amount: 2_142,
                                                    metadata: { type: "ticket_order", ticket_order_id: order.id.to_s })
      event = Stripe::Event.construct_from(id: "evt_ticket", type: "payment_intent.succeeded", data: { object: intent })
      allow_any_instance_of(StripeWebhooksController).to receive(:webhook_secrets).and_return([ "whsec_test" ])
      allow(Stripe::Webhook).to receive(:construct_event).and_return(event)

      post "/webhooks/stripe", params: "{}", headers: { "HTTP_STRIPE_SIGNATURE" => "sig" }
      expect(response).to have_http_status(:ok)
      expect(order.reload.status).to eq("paid")
      expect(order.stripe_charge_id).to eq("ch_hook")
    end
  end

  describe "a buyer's order" do
    it "lives at its private link, sends tickets again, and adds to calendar" do
      order = buy(1)
      order.update!(buyer_email: "avery@example.com")
      TicketOrderSettlement.settle!(order)

      get tickets_order_calendar_path(token: order.token)
      expect(response.media_type).to eq("text/calendar")
      expect(response.body).to include("BEGIN:VEVENT").and include("SUMMARY:")

      expect { post tickets_order_resend_path(token: order.token) }.to have_enqueued_job(TicketOrderConfirmationJob)
    end

    it "emails the tickets with a QR code each" do
      order = buy(2)
      order.update!(buyer_name: "Avery Buyer", buyer_email: "avery@example.com")
      TicketOrderSettlement.settle!(order)

      mail = TicketOrderMailer.confirmation(order.reload)
      expect(mail.to).to eq([ "avery@example.com" ])
      expect(mail.subject).to include(listing.display_title)
      expect(mail[:from].display_names).to eq([ "Stars & Garters via CocoScout" ])
      expect(mail.attachments.map(&:filename).grep(/\Aticket-/).size).to eq(2)
    end

    # The confirmation is the receipt too, and every buyer email says where
    # questions go (the theater, which is also the reply-to).
    it "puts what they paid on the confirmation, and the theater's address under every email" do
      profile.update!(support_email: "box@starsandgarters.com")
      order = buy(2)
      order.update!(buyer_name: "Avery Buyer", buyer_email: "avery@example.com")
      TicketOrderSettlement.settle!(order)

      html = TicketOrderMailer.confirmation(order.reload).html_part.body.to_s
      expect(html).to include("What you paid", "2 × General", "$40.00", ">Fees<", "$2.53", "$42.53", "paid ", "Questions about your order?", "box@starsandgarters.com")
      expect(TicketOrderMailer.confirmation(order).reply_to).to eq([ "box@starsandgarters.com" ])
    end

    # PDF tickets (advanced ticketing §7a): a page per ticket, from the order
    # page, whether or not the organization attaches them to the email.
    it "downloads the tickets as a PDF from the order page, and only once they're paid for" do
      order = buy(2)
      get tickets_order_pdf_path(token: order.token)
      expect(response).to redirect_to(tickets_order_path(token: order.token))
      expect(flash[:alert]).to eq("This order has no tickets to download.")

      TicketOrderSettlement.settle!(order)
      get tickets_order_path(token: order.token)
      expect(response.body).to include("Download tickets (PDF)", tickets_order_pdf_path(token: order.token))

      get tickets_order_pdf_path(token: order.token)
      expect(response.media_type).to eq("application/pdf")
      expect(response.headers["Content-Disposition"]).to include("attachment", "tickets-#{order.code}.pdf")
      expect(response.body).to start_with("%PDF")
      expect(response.body.scan(%r{/Type /Page\b}).size).to eq(2)

      get tickets_order_pdf_path(token: "not-a-token")
      expect(response).to have_http_status(:not_found)
    end

    it "lets a phone camera open a ticket from its QR code" do
      order = buy(1)
      TicketOrderSettlement.settle!(order)
      get tickets_ticket_path(code: order.tickets.sole.code)
      expect(response.body).to include(listing.display_title).and include("Order #{order.code}")
    end
  end
end
