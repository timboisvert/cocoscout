# frozen_string_literal: true

require "rails_helper"

# The public marketing site: the home page, the page written for each
# audience (MarketingAudiences), /for, /pricing and /ticketing. It was reviewed
# under /new before it replaced the old pages (Tim, 2026-12-05).
RSpec.describe "Public marketing site", type: :request do
  describe "the addresses it was reviewed at" do
    it "sends /new and everything under it to the real pages" do
      get "/new"
      expect(response).to redirect_to("/")
      { "/new/pricing" => "/pricing", "/new/who-its-for" => "/for", "/new/for-performers" => "/for-performers",
        "/new/for/comedy-clubs" => "/for/comedy-clubs" }.each do |from, to|
        get from
        expect(response).to redirect_to(to), from
      end
    end

    it "is open to search engines and links nowhere under /new" do
      [ root_path, pricing_path, ticketing_path, who_its_for_path, producers_path, performers_path, audience_path("comedy-clubs") ].each do |path|
        get path
        expect(response).to have_http_status(:ok), path
        expect(response.headers["X-Robots-Tag"]).to be_nil
        expect(response.body).not_to include(%(href="/new))
      end
    end
  end


  describe "GET / (the platform for every audience)" do
    before { get root_path }

    it "leads with the tagline as the headline, starting on live entertainment production" do
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('aria-label="The platform for live entertainment production"')
      expect(response.body).to include("built for live entertainment by people who actually do it.")
      expect(response.body).not_to include("Run the whole production.")
    end

    it "rolls the headline through every audience, with no pause link" do
      expect(response.body).to include('data-controller="headline-wheel"')
      MarketingAudiences::HEADLINE_PHRASES.each { |phrase| expect(response.body).to include(phrase) }
      expect(response.body).not_to include("Pause animation")
    end

    it "names the tools it replaces, QuickBooks and Mailchimp among them" do
      expect(response.body).to include("You&#39;ve been stitching productions together from tools that don&#39;t know what a show is.")
      # Crossed off in Tim's order (2026-12-11): ticketing first, Mailchimp second, Gusto last.
      list = Nokogiri::HTML(response.body).css("section").find { |section| section.text.include?("The patchwork ends here") }
      expect(list.css("s").map { |tool| tool.text.squish }).to eq(
        [ "A ticketing site", "Mailchimp", "QuickBooks", "Google Forms and Sheets", "DocuSign", "Gusto" ]
      )
      expect(list.css("li").size).to eq(6)
      expect(list.at_css("h2 + p").text).to eq("CocoScout replaces all of them with one platform built for live entertainment.")
      expect(list.text.squish).to include("Instead of", "You get", "One login for all of it.", "The same people, the same calendar, the same books.")
      expect(response.body).to include("Newsletters", "Books and accounting")
      # Pro's figures, read from what the app charges.
      expect(response.body).to include("Newsletters ticket buyers join at checkout, #{FollowerEmailAllowance::INCLUDED_PER_MONTH} emails a month included " \
                                       "and $#{FollowerEmailBlock::PRO_PRICE_CENTS / 100} for each 1,000 after that. Every campaign shows the tickets it sold.")
      expect(response.body).to include("A penny per email, with nothing to pay per month")
      expect(response.body).to include("Booked by a venue? Your followers and your ticket page come with the contract.")
    end

    it "shows Coco and offers no audience picker" do
      expect(response.body).to include("cocoscout-small.png")
      expect(response.body).not_to include("See it for")
    end

    it "asks \"Is CocoScout right for you?\" beside the other two buttons, and keeps that page out of the header" do
      buttons = Nokogiri::HTML(response.body).css("main section").first.css("a").to_h { |link| [ link.text.squish, link["href"] ] }
      expect(buttons).to include("Start free" => signup_path, "Compare plans" => "#tiers", "Is CocoScout right for you?" => "/for")
      header = Nokogiri::HTML(response.body).at_css("header")
      expect(header.text).not_to include("Who uses it")
      links = header.css("a").map { |link| link["href"] }
      expect(links).to include(pricing_path)
      expect(links).not_to include(who_its_for_path)
    end

    it "shows Coco in the headline at desktop width only" do
      coco = Nokogiri::HTML(response.body).at_css(%(main img[alt^="Coco, a black cat"]))
      expect(coco["class"].split).to include("hidden", "lg:block")
    end

    it "links to Find a Mic and includes the mobile nav drawer" do
      expect(response.body).to include(%(href="#{mics_home_path}"))
      expect(response.body).to include('data-controller="mobile-nav"')
      expect(response.body).to include('data-action="click->mobile-nav#toggle"')
    end

    it "no longer leads with the old performer-centric headline" do
      expect(response.body).not_to include("Where performers and<br>productions connect")
    end

    # Tim, 2026-12-11: sell what ticketing does and how it works with the
    # rest; the price is in the sentence, never the headline.
    it "sells ticketing by what it does, with the real fee in the sentence under the headline" do
      section = Nokogiri::HTML(response.body).at_css("section#ticketing")
      expect(section.at_css("h2").text.squish).to eq("Complete ticketing solutions, integrated seamlessly with everything else you do.")
      expect(section.at_css("h2").text).not_to include("¢")
      # The figure is read from TicketPricing so the pitch can't drift from checkout.
      expect(section.text.squish).to include("at a low flat rate of #{TicketPricing::PLATFORM_FEE_CENTS}¢ for every paid ticket, of any kind",
                                             "Buyers join your mailing list at checkout", "General admission, seats, and tables",
                                             "Work the door with your phone", "Free tickets, comps, and cash sales carry no fee at all.")
      expect(section.css("a").to_h { |link| [ link.text.squish, link["href"] ] }).to eq("See everything ticketing does" => ticketing_path)
      expect(section.at_css("svg[aria-label^='A seat chart']")).to be_present
      expect(Nokogiri::HTML(response.body).css("s").map(&:text)).to include("A ticketing site")
      expect(response.body).not_to include("2.9%") # rates differ by channel; never quote one
    end

    it "links to the ticketing page from the header and the footer" do
      page = Nokogiri::HTML(response.body)
      expect(page.css("header a").map { |link| link["href"] }.count(ticketing_path)).to eq(2) # the menu, and the phone's drawer
      expect(page.css("footer a").map { |link| link["href"] }).to include(ticketing_path)
    end
  end

  describe "GET /for-producers (the independent show producers page)" do
    before { get producers_path }

    it "keeps its address and is written for independent show producers" do
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("h1").text.squish).to eq("The platform for independent show producers")
      expect(response.body).not_to include('data-controller="headline-wheel"') # the headline stays put
      expect(response.body).to include("From the first audition to the last payout.")
      expect(response.body).to include("Did the show make money?")
      expect(Nokogiri::HTML(response.body).css("s").map(&:text).first(2)).to eq([ "A ticketing site", "Mailchimp" ])
      expect(response.body).to include("/cocoscout-small.png") # Coco
      expect(response.body).to include(%(href="#{mics_home_path}")) # shared header bridge
    end

    it "shows the ticketing segment and its way to the ticketing page" do
      section = Nokogiri::HTML(response.body).at_css("section#ticketing")
      expect(section.at_css("h2").text.squish).to eq("Complete ticketing solutions, integrated seamlessly with everything else you do.")
      expect(section.at_css("a")["href"]).to eq(ticketing_path)
      expect(Nokogiri::HTML(response.body).css("s").map(&:text)).to include("A ticketing site")
    end
  end

  describe "GET /for (every audience on one page)" do
    before { get who_its_for_path }

    it "lives at /for, and the address it had goes there" do
      expect(who_its_for_path).to eq("/for")
      expect(response).to have_http_status(:ok)
      get "/who-its-for"
      expect(response).to redirect_to("/for")
    end

    it "opens with every audience as a link to its page, by kind" do
      top = Nokogiri::HTML(response.body).css("main section").first
      expect(top.text).to include("Built for whoever runs the show.", "Find the setup that fits how you work.")
      expect(top.at_css("nav").css("p, h2")).to be_empty # the links follow the words above, with no label of their own
      links = top.css("nav a")
      expect(links.map { |link| link.text.squish }).to eq(MarketingAudiences::ORDERED.values.map { |view| view[:name] })
      expect(links.first(3).map { |link| link.text.squish }).to eq([ "Theater companies", "Nonprofit theater companies", "Nonprofit theaters" ])
      expect(links.last.text.squish).to eq("Entertainers")
      expect(links.map { |link| link["href"] }).to include(audience_path("comedy-clubs"), producers_path, performers_path)
      expect(top.at_css("img")["class"].split).to include("hidden", "lg:block") # Coco, at desktop width only
    end

    it "calls the people in the show performers and staff, and never asks for the closest one" do
      body = Nokogiri::HTML(response.body).at_css("main")
      body.css("section").first.css("nav a").each(&:remove) # the "Entertainers" link in the list keeps its name
      expect(body.text).to include("Free forever for performers and staff.", "CocoScout for performers and staff")
      expect(body.text).not_to match(/entertainers|closest to you|each one/i)
    end

    it "gives every card two lines of words and its chips" do
      cards = Nokogiri::HTML(response.body).css("main article")
      expect(cards.size).to eq(13)
      MarketingAudiences::PAGES.except("entertainers").each_value do |view|
        expect(response.body).to include(ERB::Util.html_escape(view[:line]), ERB::Util.html_escape(view[:detail]))
        view[:leads].each { |lead| expect(response.body).to include(ERB::Util.html_escape(lead)) }
      end
    end

    it "lists every audience and links each to its page" do
      MarketingAudiences::PAGES.each_value { |view| expect(response.body).to include(view[:name]).or include(view[:phrase]) }
      expect(response.body).to include(%(href="#{audience_path("comedy-clubs")}"), %(href="#{producers_path}"), %(href="#{performers_path}"))
    end
  end

  describe "the audience pages" do
    it "has one for every phrase the headline rolls through, in the same order" do
      expect(MarketingAudiences::PAGES.values.map { |view| view[:phrase] }).to eq(MarketingAudiences::HEADLINE_PHRASES.drop(1))
    end

    it "renders each with its own headline, centerpiece and sections, and no roll" do
      MarketingAudiences::PAGES.each do |slug, view|
        get view[:route] ? send(view[:route]) : audience_path(slug)
        expect(response).to have_http_status(:ok), slug
        expect(Nokogiri::HTML(response.body).at_css("h1").text.squish).to eq("The platform for #{view[:phrase]}")
        expect(response.body).to include(ERB::Util.html_escape(view[:piece][:heading]), ERB::Util.html_escape(view[:closing]))
        view[:sections].each { |section| expect(response.body).to include(ERB::Util.html_escape(section[:title])) }
        expect(response.body).to include("<figure") # the drawn centerpiece
        expect(response.body).not_to include('data-controller="headline-wheel"')
      end
    end

    it "has no em dashes in its copy" do
      expect(MarketingAudiences::PAGES.to_s).not_to include("—")
    end

    it "links every page to all the others from its headline, and to its neighbors at the end" do
      get audience_path("cabaret-lounges")
      menu = Nokogiri::HTML(response.body).at_css("#audience-menu")
      expect(menu.css("a").map { |link| link["href"] }).to eq(
        MarketingAudiences::ORDERED.map { |slug, view| view[:route] ? send(view[:route]) : audience_path(slug) }
      )
      expect(menu.at_css("a[aria-current='page']").text).to include("Cabaret lounges")
      expect(response.body).to include('data-action="audience-menu#toggle"')

      # The menu names each kind over its pages (Tim, 2026-12-27).
      expect(menu.css("p").map { |label| label.text.squish }).to eq([ "Theaters and theater companies", "Venues", "Troupes and tours", "Producers", "Performers" ])

      # Its neighbors are the pages beside it in that order, across kinds.
      neighbors = Nokogiri::HTML(response.body).at_css("nav[aria-label='More pages like this one']")
      expect(neighbors.css("a").map { |link| link["href"] }).to eq([ audience_path("comedy-clubs"), audience_path("touring-companies") ])

      # The last page wraps around to the first.
      get performers_path
      neighbors = Nokogiri::HTML(response.body).at_css("nav[aria-label='More pages like this one']")
      expect(neighbors.css("a").map { |link| link["href"] }).to eq([ audience_path("festival-organizers"), audience_path("theater-companies") ])
    end

    it "gives no two pages the same centerpiece or sections" do
      pages = MarketingAudiences::PAGES.values
      expect(pages.map { |view| view[:piece][:heading] }.uniq.size).to eq(pages.size)
      titles = pages.flat_map { |view| view[:sections].map { |section| section[:title] } }
      # Donations and season subscriptions are each on two pages, on purpose.
      expect(titles.tally.select { |_, count| count > 1 }.keys).to match_array([ "Donations", "Season subscriptions" ])
    end

    it "sends the two with an older address to it" do
      get audience_path("entertainers")
      expect(response).to redirect_to(performers_path)
      get audience_path("independent-show-producers")
      expect(response).to redirect_to(producers_path)
    end

    it "is not found for an audience with no page" do
      get "/for/theaters"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /ticketing (the page that sells ticketing)" do
    before { get ticketing_path }

    let(:page) { Nokogiri::HTML(response.body) }

    it "leads with how ticketing works with everything else, and keeps the price out of the headline" do
      expect(response).to have_http_status(:ok)
      expect(ticketing_path).to eq("/ticketing")
      headline = page.at_css("h1").text.squish
      expect(headline).to eq("Complete ticketing solutions, integrated seamlessly with everything else you do.")
      expect(headline).not_to match(/¢|\$|cast/)
      top = page.css("main section").first
      expect(top.text.squish).to include("at a low flat rate of #{TicketPricing::PLATFORM_FEE_CENTS}¢ for every paid ticket, of any kind",
                                         "Buyers join your mailing list at checkout", "you work the door with your phone")
      expect(top.css("a").to_h { |link| [ link.text.squish, link["href"] ] })
        .to eq("Start free" => signup_path(intent: "producer"), "See how it works" => "#sale", "See what it costs" => "#fees")
    end

    it "walks through one show in four parts, each a link to its section" do
      steps = page.at_css("nav[aria-label='On this page']").css("a").map { |link| link["href"] }
      expect(steps).to eq(%w[#sale #room #doors #money])
      steps.each { |anchor| expect(page.at_css("section#{anchor}")).to be_present }
      expect(response.body).not_to match(/morning after/i) # it means something else (Tim, 2026-12-11)
      expect(page.at_css("nav[aria-label='On this page']").text.squish).to include("From the day a show goes on sale to the day everyone is paid",
                                                                                 "subscriptions, and waitlists", "bookkeeping")
    end

    # The English review of 2026-12-11: the fee says what counts as a ticket,
    # nothing happens "by itself", and the sample night adds up.
    it "says what the 50¢ counts, and that ticketing is what Pro adds" do
      fees = page.at_css("section#fees").text.squish
      expect(fees).to include("one for each person it admits, so a four-pack is $2.00",
                              "A course seat and a donation count as one ticket each, and products carry no fee.",
                              "it is a little less when you absorb the fees")
      expect(response.body).not_to match(/by (them|it)sel(f|ves)|fill themselves|a ticket for any kind/)
      expect(response.body).to include("add Pro when you&#39;re ready to sell tickets")
    end

    it "draws one night whose numbers add up" do
      money = page.at_css("section#money").text.squish
      expect(money).to include("$2,700.00", "136 paid tickets and 6 comps", "− $1,620.00", "Left for you", "$905.00")
      expect(16 * 35 + 79 * 20 + 17 * 12 + 4 * 64 + 4 * 10 + 4 * 15).to eq(2700) # the ticket types' sales
      expect(page.text).not_to include("December 5", "December 6", "December 17")
    end

    it "names general admission first and never pictures price rules" do
      room = page.at_css("section#room")
      expect(room.at_css("h2").text).to start_with("General admission")
      expect(room.css("li h3").first.text).to eq("General admission in a minute")
      # Price rules are one line in the full list, and nowhere higher (Tim: "It scares some people").
      expect(response.body.scan(/price rules/i).size).to eq(1)
      expect(response.body).not_to match(/dynamic pricing|prices that change/i)
    end

    it "draws its pictures rather than showing screenshots, and nothing in them can be typed into" do
      expect(page.css("main figure").size).to be >= 10
      expect(page.at_css("svg[aria-label^='A seat chart']")).to be_present
      expect(page.css("main input, main textarea, main select, main button")).to be_empty
      expect(page.css("main img").map { |image| image["src"] }).to eq([ "/cocoscout-small.png" ]) # Coco, in the closing band
    end

    it "works one ticket out at the real fees, both ways, without quoting a card rate" do
      fees = page.at_css("section#fees figure").css("dt, dd").map { |cell| cell.text.squish }.join(" ")
      words = page.at_css("section#fees").text.squish
      buyer = TicketPricing.quote(items: [ { price_cents: 2000 } ], fee_mode: "buyer")
      org = TicketPricing.quote(items: [ { price_cents: 2000 } ], fee_mode: "org")
      dollars = ->(cents) { format("$%.2f", cents / 100.0) }
      expect(words).to include("at $#{SubscriptionPlan::PRO_MONTHLY_CENTS / 100} a month or $#{SubscriptionPlan::PRO_ANNUAL_CENTS / 100} a year",
                              "Each paid ticket carries a #{TicketPricing::PLATFORM_FEE_CENTS}¢ fee")
      expect(fees).to include("The buyer pays #{dollars.(buyer.total_cents)} You keep #{dollars.(buyer.org_net_cents)}",
                              "You keep #{dollars.(org.org_net_cents)}")
      expect(response.body).not_to match(/\d\.\d%/)
    end

    it "talks about tools, and uses the words the app uses" do
      text = page.at_css("main").text
      expect(text).to include("Work the door with your phone.", "connect Claude, ChatGPT, and other tools", "Multi-show passes", "Group sales")
      expect(text).not_to match(/\bAI\b|Stripe|your theater|—/)
      expect(response.body).not_to include("&amp;amp;")
    end

    it "ends on the sign-up band, with the plans as the second button" do
      band = page.css("main section").last
      expect(band.text).to include("Put your next show on sale.")
      expect(band.css("a").to_h { |link| [ link.text.squish, link["href"] ] }).to eq("Start free" => signup_path(intent: "producer"), "Compare plans" => pricing_path)
    end
  end

  describe "GET /pricing" do
    before { get pricing_path }

    it "draws Pro as a low base plus fees only for what is used, at the real figures" do
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("A low base. Then only what you use.")
      expect(response.body).to include("a month, flat")
      expect(response.body).to include("#{TicketPricing::PLATFORM_FEE_CENTS}¢", "per paid ticket")
      expect(response.body).to include("per performer, per month", "per staff member, per month")
      expect(response.body).to include("When you send newsletters", "On Producer, your first 250 email credits are included, and after that 1,000 email credits are $10, purchased when you need them.",
                                       "On Pro, 500 email credits are included each month.", "per 1,000 more email credits on Pro")
      expect(response.body).not_to include("What a month on Pro costs")
    end

    it "answers the ticketing and card processing questions" do
      expect(response.body).to include("What does ticketing cost?")
      expect(response.body).to include("Do you take a cut of the card processing?")
      expect(response.body).to include("What do emails cost?")
    end

    # Newsletters is on every plan, and the plan changes only the price
    # (Tim, 2026-12-06). Every figure is read from what the app charges.
    it "gives both prices for newsletters, and never lists them as a reason for Pro" do
      body = CGI.unescapeHTML(response.body)
      expect(body).to include("Newsletters, with your first 250 email credits included, then 1,000 for $10")
      expect(body).to include("Newsletters, with 500 email credits per month included, then 1,000 for $5")
      expect(body).to include("First 250 email credits included, then 1,000 for $10", "500 email credits per month included, then 1,000 for $5",
                              "A mailing list from every contract", "A ticket page for your contracted dates")
      expect(body).to include("Newsletters work on every plan.", "Do I need a plan to send a newsletter?",
                              "One email credit sends one email to one person.", "Email credits you purchase never expire.")
      expect(body).not_to include("emails are included", "Emails you buy")
      expect(body).not_to include("send emails to your mailing lists, pay your people")
      # $3 is still what a paid performer costs per month; it is no longer a price for emails.
      expect(body).not_to include("$3 per 1,000", "1,000 more for $3", "1,000 for $3")
    end

    it "puts books in Pro" do
      expect(response.body).to include("Books &amp; accounting")
    end

    it "offers monthly or yearly billing" do
      expect(response.body).to include('data-controller="billing-period"', "Pay monthly", "Pay yearly")
    end

    # All of ticketing is in Pro (advanced ticketing plan, D1): Enterprise is
    # support and onboarding, never a feature gate, so it claims no ticketing.
    it "keeps every part of ticketing in Pro, with none of it in Enterprise" do
      expect(response.body).not_to include("Advanced ticketing", "Patron CRM")
      expect(response.body).to include("Ticketing: your own box office, #{TicketPricing::PLATFORM_FEE_CENTS}¢ a paid ticket")
      expect(response.body).not_to include("Reserved seating</td>")
    end

    it "no longer claims there is no per-transaction cut, which the ticket fee contradicts" do
      expect(response.body).not_to include("no per-transaction cut")
      expect(response.body).to include("no cut of what you pay out")
    end
  end

  describe "GET /for-performers (the entertainers page)" do
    it "keeps its address, is free, and cross-links Find a Mic" do
      get performers_path
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("h1").text.squish).to eq("The platform for entertainers")
      expect(response.body).to include("One profile for every company that books you.")
      expect(response.body).to include("Free forever for performers and staff.")
      expect(response.body).to include(%(href="#{mics_home_path}"))
      expect(response.body).not_to include('id="tiers"') # nothing to buy
    end
  end

  describe "GET /sketchfest (taken down)" do
    it "sends old flyer links to the home page" do
      get "/sketchfest"
      expect(response).to redirect_to("/")
      get "/sketchfest/qr"
      expect(response).to redirect_to("/")
    end
  end

  describe "GET /mics (Find a Mic identity + CocoScout bridge)" do
    it "reads as its own site and bridges back to CocoScout in the footer" do
      get mics_home_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Find a Mic")
      expect(response.body).to include("by CocoScout")
      # The producer bridge lives in the footer (not the top nav), as an
      # absolute cocoscout.com link.
      expect(response.body).to include("cocoscout.com/for-producers")
    end
  end

  describe "auth pages" do
    # One single-column shell (shared/auth/_shell); the pitch lives on the
    # marketing pages, not here.
    it "sign in renders as one screen for signing in and creating an account" do
      get signin_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Sign in or create an account", "Email address")
    end

    it "sign up leads to the same screen" do
      get signup_path
      expect(response).to redirect_to(signin_path)
    end
  end
end
