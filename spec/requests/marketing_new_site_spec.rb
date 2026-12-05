# frozen_string_literal: true

require "rails_helper"

# The redesigned marketing site, live under /new while it is reviewed (Tim,
# 2026-12-05). The site at / is covered by marketing_spec.rb and stays as it
# is. When the redesign launches, these examples replace the ones there.
RSpec.describe "The redesigned marketing site, under /new", type: :request do
  describe "living under /new" do
    it "keeps every link between its pages under /new, and tells search engines to stay away" do
      [ preview_root_path, preview_pricing_path, preview_who_its_for_path, preview_producers_path,
        preview_performers_path, preview_audience_path("comedy-clubs") ].each do |path|
        get path
        expect(response).to have_http_status(:ok), path
        expect(response.headers["X-Robots-Tag"]).to eq("noindex")
        links = Nokogiri::HTML(response.body).css("a").map { |link| link["href"].to_s }
        expect(links.grep(%r{\A/(#|\z|pricing|who-its-for|for-producers|for-performers|for/)})).to be_empty, path
        expect(links).to include("/new/pricing", "/new/who-its-for")
      end
    end

    it "leaves the site at / as it was" do
      { root_path => "Run the whole production", pricing_path => "Pricing", producers_path => "The command center for live entertainment.",
        performers_path => "Your whole performing life, in one place." }.each do |path, words|
        get path
        expect(response.body).to include(words), path
        expect(response.headers["X-Robots-Tag"]).to be_nil
        expect(response.body).not_to include(%(href="/new))
      end
      get "/who-its-for"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /new (the platform for every audience)" do
    before { get preview_root_path }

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
      expect(response.body).to include("You&#39;ve been running productions on tools that were never built for it.")
      expect(response.body).to include("Instead of QuickBooks", "Instead of Mailchimp")
      expect(response.body).to include("Mailing lists", "Books and accounting")
    end

    it "shows Coco and offers no audience picker" do
      expect(response.body).to include("cocoscout-small.png")
      expect(response.body).not_to include("See it for")
    end

    it "links to the audience index and pricing from the header" do
      expect(response.body).to include(%(href="#{preview_who_its_for_path}"), %(href="#{preview_pricing_path}"))
    end

    it "links to Find a Mic and includes the mobile nav drawer" do
      expect(response.body).to include(%(href="#{mics_home_path}"))
      expect(response.body).to include('data-controller="mobile-nav"')
      expect(response.body).to include('data-action="click->mobile-nav#toggle"')
    end

    it "no longer leads with the old performer-centric headline" do
      expect(response.body).not_to include("Where performers and<br>productions connect")
    end

    it "sells ticketing as a headline feature at the real per-ticket fee" do
      # The figure is read from TicketPricing so the pitch can't drift from checkout.
      expect(response.body).to include("Sell tickets for #{TicketPricing::PLATFORM_FEE_CENTS}¢ a ticket.")
      expect(response.body).to include("Instead of a ticketing site")
      expect(response.body).to include("for free tickets, comps &amp; cash sales")
      expect(response.body).to include("standard card processing, nothing added")
      expect(response.body).not_to include("2.9%") # rates differ by channel; never quote one
    end
  end

  describe "GET /for-producers (the independent show producers page)" do
    before { get preview_producers_path }

    it "keeps its address and is written for independent show producers" do
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("h1").text.squish).to eq("The platform for independent show producers")
      expect(response.body).not_to include('data-controller="headline-wheel"') # the headline stays put
      expect(response.body).to include("From the first audition to the last payout.")
      expect(response.body).to include("Did the show make money?", "Instead of Mailchimp")
      expect(response.body).to include("/cocoscout-small.png") # Coco
      expect(response.body).to include(%(href="#{mics_home_path}")) # shared header bridge
    end

    it "sells ticketing at 50¢ a ticket" do
      expect(response.body).to include("Sell tickets for #{TicketPricing::PLATFORM_FEE_CENTS}¢ a ticket.")
      expect(response.body).to include("Instead of a ticketing site")
    end
  end

  describe "GET /who-its-for" do
    before { get preview_who_its_for_path }

    it "lists every audience and links each to its page" do
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("If you run productions, CocoScout is for you.")
      MarketingAudiences::PAGES.each_value { |view| expect(response.body).to include(view[:name]).or include(view[:phrase]) }
      expect(response.body).to include(%(href="#{preview_audience_path("comedy-clubs")}"), %(href="#{preview_producers_path}"), %(href="#{preview_performers_path}"))
    end
  end

  describe "the audience pages" do
    it "has one for every phrase the headline rolls through, in the same order" do
      expect(MarketingAudiences::PAGES.values.map { |view| view[:phrase] }).to eq(MarketingAudiences::HEADLINE_PHRASES.drop(1))
    end

    it "renders each with its own headline, centerpiece and sections, and no roll" do
      MarketingAudiences::PAGES.each do |slug, view|
        get view[:route] ? send(:"preview_#{view[:route]}") : preview_audience_path(slug)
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
      get preview_audience_path("cabaret-lounges")
      menu = Nokogiri::HTML(response.body).at_css("#audience-menu")
      expect(menu.css("a").map { |link| link["href"] }).to eq(
        MarketingAudiences::PAGES.map { |slug, view| view[:route] ? send(:"preview_#{view[:route]}") : preview_audience_path(slug) }
      )
      expect(menu.at_css("a[aria-current='page']").text).to include("Cabaret lounges")
      expect(response.body).to include('data-action="audience-menu#toggle"')

      # The last page wraps around to the first.
      neighbors = Nokogiri::HTML(response.body).at_css("nav[aria-label='More pages like this one']")
      expect(neighbors.css("a").map { |link| link["href"] }).to eq([ preview_audience_path("improv-troupes"), preview_audience_path("nonprofit-theaters") ])
    end

    it "gives no two pages the same centerpiece or sections" do
      pages = MarketingAudiences::PAGES.values
      expect(pages.map { |view| view[:piece][:heading] }.uniq.size).to eq(pages.size)
      titles = pages.flat_map { |view| view[:sections].map { |section| section[:title] } }
      # Donations and season subscriptions are each on two pages, on purpose.
      expect(titles.tally.select { |_, count| count > 1 }.keys).to match_array([ "Donations", "Season subscriptions" ])
    end

    it "sends the two with an older address to it" do
      get preview_audience_path("entertainers")
      expect(response).to redirect_to(preview_performers_path)
      get preview_audience_path("independent-show-producers")
      expect(response).to redirect_to(preview_producers_path)
    end

    it "is not found for an audience with no page" do
      get "/new/for/theaters"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /pricing" do
    before { get preview_pricing_path }

    it "draws Pro as a low base plus fees only for what is used, at the real figures" do
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("A low base. Then only what you use.")
      expect(response.body).to include("a month, flat")
      expect(response.body).to include("#{TicketPricing::PLATFORM_FEE_CENTS}¢", "per paid ticket")
      expect(response.body).to include("per performer, per month", "per staff member, per month")
      expect(response.body).to include("When you send more than #{FollowerEmailAllowance::INCLUDED_PER_MONTH} emails in a month")
      expect(response.body).not_to include("What a month on Pro costs")
    end

    it "answers the ticketing and card processing questions" do
      expect(response.body).to include("What does ticketing cost?")
      expect(response.body).to include("Do you take a cut of the card processing?")
      expect(response.body).to include("What do emails cost?")
    end

    it "puts mailing lists and books in Pro" do
      expect(response.body).to include("Mailing lists, with #{FollowerEmailAllowance::INCLUDED_PER_MONTH} emails a month included")
      expect(response.body).to include("Books &amp; accounting")
    end

    it "offers monthly or yearly billing" do
      expect(response.body).to include('data-controller="billing-period"', "Pay monthly", "Pay yearly")
    end

    it "names advanced ticketing as an Enterprise direction, not a Pro feature" do
      expect(response.body).to include("Advanced ticketing: reserved seating, subscriptions, group sales")
      expect(response.body).to include("Patron CRM &amp; donations")
      # Nothing here is built yet, so the comparison table keeps ticketing as one row.
      expect(response.body).not_to include("Reserved seating</td>")
    end

    it "no longer claims there is no per-transaction cut, which the ticket fee contradicts" do
      expect(response.body).not_to include("no per-transaction cut")
      expect(response.body).to include("no cut of what you pay out")
    end
  end

  describe "GET /for-performers (the entertainers page)" do
    it "keeps its address, is free, and cross-links Find a Mic" do
      get preview_performers_path
      expect(response).to have_http_status(:ok)
      expect(Nokogiri::HTML(response.body).at_css("h1").text.squish).to eq("The platform for entertainers")
      expect(response.body).to include("One profile for every company that books you.")
      expect(response.body).to include("Free forever for performers and staff.")
      expect(response.body).to include(%(href="#{mics_home_path}"))
      expect(response.body).not_to include('id="tiers"') # nothing to buy
    end
  end
end
