# frozen_string_literal: true

require "rails_helper"

# An organization's ticket page for its dates under contract with other
# organizations (ContractTicketPage; Newsletters, step 2; Tim, 2026-12-06:
# "Give contractors a public facing ticket box office page for their
# contracted shows if they don't have their own box office. Add contracted
# stuff to their box office page if they have one already.").
RSpec.describe "A contractor's ticket page", type: :request, landing: false do
  # The organization that wrote the contract and sells the tickets.
  let!(:owner) { create(:user) }
  let!(:venue) { create(:organization, :pro, owner: owner, name: "Stars and Garters") }
  let!(:location) { create(:location, organization: venue, name: "Main room") }
  # The contractor, who runs an organization of their own with no box office.
  let!(:user) { create(:user) }
  let!(:person) { create(:person, user: user, name: "Thea Example") }
  let!(:theirs) { create(:organization, owner: user, name: "The Holly Problem") }
  let!(:contractor) { create(:contractor, organization: venue, person: person) }
  let!(:production) { create(:production, organization: venue, production_type: "third_party", name: "The Holly Problem", tagline: "Six people, one cabin.") }
  let!(:contract) do
    create(:contract, :active, organization: venue, production: production, contractor: contractor,
                               contractor_name: contractor.name, contractor_email: contractor.email)
  end
  let(:night) { 3.weeks.from_now.in_time_zone(venue.time_zone).change(hour: 20, min: 0) }
  let!(:rental) { contract.space_rentals.create!(location: location, starts_at: night, ends_at: night + 2.hours, confirmed: true) }
  let!(:contract_show) { production.shows.create!(date_and_time: night, duration_minutes: 120, location: location, space_rental: rental) }
  let!(:their_production) { create(:production, organization: theirs, name: "The Holly Problem") }
  let!(:listing) do
    TicketingProfile.for(venue).update!(enabled: true)
    create(:ticket_listing, organization: venue, production: production, show: contract_show, status: "on_sale").tap do |one|
      create(:ticket_tier, ticket_listing: one, name: "General", price_cents: 2000, quantity: 60)
    end
  end
  let(:profile) { TicketingProfile.for(theirs) }
  let(:page) { tickets_box_office_path(org: profile.slug) }

  before do
    create(:organization_role, :manager, user: owner, organization: venue)
    create(:organization_role, :manager, user: user, organization: theirs)
    user.update!(default_person: person)
    FollowerTemplates.ensure!
    connection = ContractConnections.request!(contract: contract, user: user, organization: theirs, production: their_production)
    ContractConnections.accept!(connection, user: owner)
  end

  def doc = Nokogiri::HTML(response.body)

  describe "with no box office of its own" do
    it "is public at an address made from its name, with a card per show and each date's button to the seller's page" do
      expect(profile.slug).to eq("the-holly-problem")
      expect(profile).not_to be_enabled

      get page
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("Preview")
      card = doc.at_css("[data-contract-card='#{contract.id}']")
      expect(card.text.squish).to include("The Holly Problem", "Six people, one cabin.", "At Main room · Tickets from Stars and Garters")
      row = card.at_css("[data-date-row]")
      expect(row.text.squish).to include(night.strftime("%A, %B %-d"), "at 8:00 PM", "from $", "Purchase tickets")
      link = row.at_css("a")["href"]
      expect(link).to start_with("/tickets/#{TicketingProfile.for(venue).slug}/#{listing.slug}")
      expect(link).to include("utm_campaign=tp-#{theirs.id}")
      # The page sells nothing itself, and has a Follow box.
      expect(response.body).to include("Tickets are sold by the organization named with each show.", "Get news from The Holly Problem")
      # Nothing under the page: it has no dates of its own to open.
      get tickets_event_path(org: profile.slug, event: listing.slug)
      expect(response).to have_http_status(:not_found)
    end

    it "is nobody's page until a contract is connected to the organization" do
      other = create(:organization, name: "No Contracts Yet")
      get tickets_box_office_path(org: TicketingProfile.for(other).slug)
      expect(response).to have_http_status(:not_found)
    end

    it "shows a sold-out date with a way to see it, and says so when nothing is on sale" do
      allow_any_instance_of(TicketListing).to receive(:inventory).and_return(double(sold_out?: true, remaining: 0))
      get page
      row = doc.at_css("[data-date-row]").text.squish
      expect(row).to include("Sold out", "See the date")
      expect(row).not_to include("Purchase tickets")
      allow_any_instance_of(TicketListing).to receive(:inventory).and_call_original

      listing.update!(status: "draft")
      get page
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("No shows on sale right now. Check back soon.", "Get news from The Holly Problem")
      expect(doc.at_css("[data-contract-card]")).to be_nil
    end

    it "lists a date sold somewhere else with a button to that link" do
      listing.update!(status: "draft")
      production.update!(tickets_mode: "elsewhere", tickets_url: "https://www.eventbrite.com/e/holly")
      get page
      row = doc.at_css("[data-date-row]")
      expect(row.text.squish).to include("Tickets at another site", "Get tickets")
      expect(row.at_css("a")["href"]).to eq("https://www.eventbrite.com/e/holly")
      expect(doc.at_css("[data-contract-card]").text).to include("Tickets at another site")
    end

    it "shows a long run's next dates, with the rest under More dates and no count of them" do
      later = (1..5).map do |week|
        at = night + week.weeks
        booked = contract.space_rentals.create!(location: location, starts_at: at, ends_at: at + 2.hours, confirmed: true)
        show = production.shows.create!(date_and_time: at, duration_minutes: 120, location: location, space_rental: booked)
        create(:ticket_listing, organization: venue, production: production, show: show, status: "on_sale").tap do |one|
          create(:ticket_tier, ticket_listing: one, name: "General", price_cents: 2000, quantity: 60)
        end
        at
      end

      get page
      card = doc.at_css("[data-contract-card='#{contract.id}']")
      expect(card.css("[data-date-row]").size).to eq(6)
      more = card.at_css("details[data-more-dates]")
      expect(more.at_css("summary").text).to include("More dates", "Fewer dates")
      expect(more.css("[data-date-row]").size).to eq(2)
      expect(more.text).to include(later.last.strftime("%A, %B %-d"))
      expect(card.text).not_to match(/\b6 dates\b|\b2 more\b/)
    end

    it "drops a date that is canceled or past, and a contract that ended" do
      contract_show.update!(canceled: true)
      get page
      expect(doc.at_css("[data-contract-card]")).to be_nil

      contract_show.update!(canceled: false)
      contract.update_columns(status: "completed")
      get page
      expect(response).to have_http_status(:ok)
      expect(doc.at_css("[data-contract-card]")).to be_nil
    end

    it "leaves the dates off when the organization switches them off, or leaves that show off" do
      profile.update!(contract_dates_left_off: [ contract.id ])
      get page
      expect(doc.at_css("[data-contract-card]")).to be_nil

      profile.update!(contract_dates_left_off: [], contract_dates: false)
      get page
      expect(doc.at_css("[data-contract-card]")).to be_nil

      profile.update!(contract_dates: true)
      get page
      expect(doc.at_css("[data-contract-card]")).to be_present
    end
  end

  describe "following from the page" do
    include ActiveJob::TestHelper

    def confirm_link
      mail = ActionMailer::Base.deliveries.last
      mail.html_part ? mail.html_part.body.to_s[%r{/followers/confirm/[^"]+}] : mail.body.to_s[%r{/followers/confirm/[^"]+}]
    end

    it "sends one email, and makes the follower only when its link is clicked" do
      perform_enqueued_jobs do
        post tickets_page_follow_path(org: profile.slug), params: { email: " Jordan@Example.com " }
      end
      expect(response).to redirect_to(tickets_box_office_path(org: profile.slug, follow: "sent", anchor: "follow"))
      follow_redirect!
      expect(doc.at_css("[data-page-follow]").text.squish).to include("Check your email", "We sent a link to jordan@example.com.")
      expect(theirs.followers).to be_empty

      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq([ "jordan@example.com" ])
      expect(mail.subject).to eq("Confirm that you want news from The Holly Problem")

      get confirm_link
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("You&#39;re following The Holly Problem").or include("You're following The Holly Problem")
      follower = theirs.followers.sole
      expect(follower).to have_attributes(email: "jordan@example.com", status: "subscribed")
      expect(follower.mailing_lists.map(&:kind)).to eq([ "main" ])
      expect(follower.follower_sources.map(&:kind)).to eq([ "page" ])
      # Nothing of the seller's: only the organization whose page it is gets this follower.
      expect(venue.followers).to be_empty

      # The link again adds nothing.
      get confirm_link
      expect(theirs.followers.count).to eq(1)
      expect(follower.reload.follower_sources.count).to eq(1)
    end

    it "answers the same for an address that already follows, and emails that it does" do
      follower = Follower.for!(theirs, "jordan@example.com")
      MailingList.main_for!(theirs).mailing_list_memberships.create!(follower: follower)

      perform_enqueued_jobs { post tickets_page_follow_path(org: profile.slug), params: { email: "jordan@example.com" } }
      follow_redirect!
      expect(doc.at_css("[data-page-follow]").text.squish).to include("Check your email")
      expect(ActionMailer::Base.deliveries.last.subject).to eq("You already follow The Holly Problem")
    end

    it "lets someone who stopped following follow again" do
      follower = Follower.for!(theirs, "jordan@example.com")
      follower.unsubscribe!
      get follow_confirm_path(token: TicketPageFollow.token_for(theirs, "jordan@example.com"))
      expect(follower.reload).to be_subscribed
    end

    it "sends nothing for the trap field or a bad address, and an old link adds nobody" do
      expect do
        post tickets_page_follow_path(org: profile.slug), params: { email: "bot@example.com", website: "http://spam.example" }
      end.not_to have_enqueued_mail
      expect(response).to redirect_to(tickets_box_office_path(org: profile.slug, follow: "sent", anchor: "follow"))

      expect { post tickets_page_follow_path(org: profile.slug), params: { email: "not an address" } }.not_to have_enqueued_mail
      expect(flash[:alert]).to eq("Enter an email address to follow The Holly Problem.")

      token = TicketPageFollow.token_for(theirs, "late@example.com")
      travel_to(8.days.from_now) do
        get follow_confirm_path(token: token)
        expect(response.body).to include("That link no longer works")
      end
      expect(theirs.followers).to be_empty
    end
  end

  describe "the buyer's path" do
    it "shows the way back on the seller's page only to someone who came from the page, and counts the tickets sold from it" do
      seller_slug = TicketingProfile.for(venue).slug
      get page
      get tickets_event_path(org: seller_slug, event: listing.slug)
      expect(response.body).not_to include("data-more-from")

      get tickets_event_path(org: seller_slug, event: listing.slug, utm_campaign: "tp-#{theirs.id}")
      back = doc.at_css("[data-more-from] a")
      expect(back.text).to eq("← More from The Holly Problem")
      expect(back["href"]).to eq(page)

      # The campaign is remembered for the checkout that follows.
      tier = listing.ticket_tiers.first
      post tickets_start_checkout_path(org: seller_slug, event: listing.slug), params: { quantities: { tier.id.to_s => "2" } }
      order = TicketOrder.last
      expect(order.utm["campaign"]).to eq("tp-#{theirs.id}")

      expect(ContractTicketPage.sold_words(theirs, [ listing.id ])).to be_nil
      order.update_columns(status: "paid", paid_at: Time.current)
      order.tickets.update_all(status: "valid") if order.tickets.any?
      other = create(:ticket_order, ticket_listing: listing, status: "paid", paid_at: Time.current, buyer_email: "walk@example.com")
      3.times { create(:ticket, ticket_order: other, ticket_tier: tier) }
      sold = order.tickets.where(status: Ticket::SOLD_STATUSES).count
      expect(sold).to be_positive
      expect(ContractTicketPage.sold_words(theirs, [ listing.id ])).to eq("#{sold} of these #{sold + 3} tickets were sold from your page.")
    end
  end

  describe "the organization's own side" do
    def sign_in(who)
      post handle_signin_path, params: { email_address: who.email_address, password: who.password }
    end

    before do
      sign_in(user)
      post set_organization_path(id: theirs.id)
    end

    it "has the card on Ticketing, on the free plan, with the address and what the page sold" do
      get manage_ticketing_path
      follow_redirect! while response.redirect?
      card = doc.at_css("[data-your-ticket-page]")
      expect(card.text.squish).to include("Your ticket page", "One address with every date you have under contract.")
      expect(card.to_html).to include(ShortLink.canonical_for!(TicketingProfile.find_by!(slug: "the-holly-problem")).short_path)
      expect(card.to_html).not_to include("/tickets/the-holly-problem")
      expect(card.at_css("[data-sold-from-page]")).to be_nil

      order = create(:ticket_order, ticket_listing: listing, status: "paid", paid_at: 1.day.ago, utm: { "campaign" => "tp-#{theirs.id}" })
      2.times { create(:ticket, ticket_order: order, ticket_tier: listing.ticket_tiers.first) }
      get manage_sold_elsewhere_path
      expect(doc.at_css("[data-sold-from-page]").text.squish).to eq("2 tickets were sold from your page in the last 30 days.")

      get manage_production_sales_path(their_production)
      expect(doc.at_css("[data-sold-from-page]").text.squish).to eq("All 2 of these tickets were sold from your page.")
    end

    it "has settings for the page in four boxes: the address, the colors, the top of the page, and the dates on it" do
      get manage_ticket_page_path
      expect(response).to have_http_status(:ok)
      expect(doc.css("[data-settings-card]").map { |card| [ card["data-settings-card"], card.at_css("h2").text.squish ] })
        .to eq([ [ "page-address", "Address" ], [ "page-colors", "Colors" ], [ "page-top", "Top of the page" ], [ "page-dates", "Dates on your page" ] ])
      # The address box: the short link to share, the full address it opens, and the way to change it.
      address = doc.at_css("[data-page-address]")
      expect(address.at_css("[data-short-link]").text.squish)
        .to include("The link to share", ShortLink.canonical_for!(profile).short_path, "Put this short link on posters, in programs, and in your profile.")
      expect(address.at_css("[data-full-address]").text.squish).to include("It opens this address", "/tickets/the-holly-problem", "Change the address")
      expect(address.at_css("button[data-modal-id='change-address-modal']")).to be_present
      # The line under the title names what the page has, with no link in it.
      expect(doc.css("p a")).to be_empty
      expect(doc.at_css("[data-contract-dates]").text.squish).to include("Show dates under contract with other organizations", "The Holly Problem, sold by Stars and Garters")

      patch manage_ticket_page_path, params: { ticketing_profile: { welcome_line: "  A holiday that will not end.  " },
                                               contract_dates: "1", listed_contract_ids: [ contract.id ], shown_contract_ids: [] }
      expect(response).to redirect_to(manage_ticket_page_path)
      expect(profile.reload).to have_attributes(welcome_line: "A holiday that will not end.", contract_dates: true, contract_dates_left_off: [ contract.id ])
      get manage_ticket_page_path
      expect(doc.at_css("[data-contract-dates]").text).to include("Left off your page")
      get page
      expect(response.body).to include("A holiday that will not end.")
      expect(doc.at_css("[data-contract-card]")).to be_nil

      patch manage_ticket_page_path, params: { contract_dates: "0", listed_contract_ids: [ contract.id ], shown_contract_ids: [ contract.id ] }
      expect(profile.reload).to have_attributes(contract_dates: false, contract_dates_left_off: [])

      patch manage_ticket_page_colors_path, params: { page_colors: { background: "#101010" } }
      expect(response).to redirect_to(manage_ticket_page_path)
    end

    # Tim, 2026-12-08: an organization changed its name, and its page kept the old one.
    describe "changing the address" do
      let(:check) { ->(wanted) { get(manage_ticket_page_address_check_path(address: wanted)) && response.parsed_body } }

      it "suggests one from the organization's name, in a window that checks an address as it is typed" do
        get manage_ticket_page_path
        window = doc.at_css("#change-address-modal")
        expect(window["class"]).to include("hidden")
        expect(window.at_css("form[action='#{manage_ticket_page_address_path}'] input[name=address]")["value"]).to eq("the-holly-problem")
        # The name still makes the address it has, so there is nothing to suggest.
        expect(window.at_css("[data-suggested-address]")).to be_nil
        expect(window.text.squish).to include("Change your page's address", "The address your page has now keeps working", "Your short link stays the same.", "Save the address")

        theirs.update!(name: "Thea and Company")
        get manage_ticket_page_path
        suggestion = doc.at_css("#change-address-modal [data-suggested-address]")
        expect(suggestion["data-suggested-address"]).to eq("thea-and-company")
        expect(suggestion.text.squish).to eq("From your organization's name, and free thea-and-company Use this one")
        expect(suggestion.at_css("button[data-address='thea-and-company']")).to be_present

        expect(check.("thea-and-company")).to include("free" => true, "current" => false, "message" => nil)
        expect(check.("The-Holly-Problem ")).to include("free" => true, "current" => true)
        expect(check.(TicketingProfile.for(venue).slug)).to include("free" => false, "message" => "Another organization has that address. Please choose another.")
        expect(check.("checkout")).to include("free" => false, "message" => "CocoScout uses that word for its own pages. Please choose another.")
        expect(check.("a")["message"]).to start_with("An address is 3 to 50 lowercase letters, numbers, and dashes")
        expect(check.("")).to include("free" => false, "message" => "Enter an address.")
      end

      it "moves the page, and the old address and the short link still open it" do
        short = ShortLink.canonical_for!(profile)
        patch manage_ticket_page_address_path, params: { address: " Thea-And-Company " }
        expect(response).to redirect_to(manage_ticket_page_path)
        expect(flash[:notice]).to eq("Your ticket page is now at www.example.com/tickets/thea-and-company. The old address still opens it, and your short link is the same.")
          .or eq("Your ticket page is now at example.com/tickets/thea-and-company. The old address still opens it, and your short link is the same.")
        expect(profile.reload).to have_attributes(slug: "thea-and-company", previous_slugs: [ "the-holly-problem" ])
        expect(ShortLink.canonical_for!(profile)).to eq(short)

        get tickets_box_office_path(org: "the-holly-problem")
        expect(response).to have_http_status(:moved_permanently)
        expect(response).to redirect_to(tickets_box_office_path(org: "thea-and-company"))
        get manage_ticket_page_path
        expect(doc.at_css("[data-full-address]").text.squish).to include("/tickets/thea-and-company")

        # It can go back to an address it had before.
        patch manage_ticket_page_address_path, params: { address: "the-holly-problem" }
        expect(profile.reload).to have_attributes(slug: "the-holly-problem", previous_slugs: [ "thea-and-company" ])
      end

      it "refuses an address another organization has, and opens the window again with why" do
        taken = TicketingProfile.for(venue).slug
        patch manage_ticket_page_address_path, params: { address: taken }
        expect(response).to redirect_to(manage_ticket_page_path(change_address: taken))
        expect(profile.reload.slug).to eq("the-holly-problem")
        follow_redirect!
        window = doc.at_css("#change-address-modal")
        expect(window["class"]).not_to include("hidden")
        expect(window.at_css("input[name=address]")["value"]).to eq(taken)
        expect(window.at_css("[data-address-status]").text.squish).to eq("Another organization has that address. Please choose another.")

        patch manage_ticket_page_address_path, params: { address: "the-holly-problem" }
        expect(flash[:notice]).to eq("The address is the same as before.")
      end
    end

    it "lists people who followed from the page on Newsletters, with their address in full" do
      TicketPageFollow.confirm!(theirs, "jordan@example.com")
      get manage_newsletter_followers_path
      expect(response).to have_http_status(:ok)
      page = Nokogiri::HTML(response.body)
      expect(page.at_css("[data-where-people-join]").text.squish).to include("1 following you", "Your ticket page")
      expect(page.at_css("[data-followers]").text).to include("jordan@example.com", "Your ticket page")
      # Newsletters is whole on every plan (step 3), so the organization can email them.
      expect(OpenSections.state(theirs, :mailing_lists)).to eq(:full)
    end

    it "shows the organization that sells the page's address on the contract" do
      profile
      sign_in(owner)
      post set_organization_path(id: venue.id)
      get manage_contract_path(contract)
      row = doc.at_css("[data-contract-ticket-page-row]")
      expect(row.text.squish).to include("ticket page", ShortLink.canonical_for!(TicketingProfile.find_by!(slug: "the-holly-problem")).short_path, "Lists these dates, with buttons to your pages.")
      expect(row.text).not_to include("/tickets/")
    end
  end

  describe "with a box office already" do
    let!(:own_production) { create(:production, organization: theirs, name: "Holly at Home") }
    let!(:own_location) { create(:location, organization: theirs, name: "The Parlor") }
    let!(:own_show) { own_production.shows.create!(date_and_time: night + 1.day, duration_minutes: 90, location: own_location) }
    let!(:own_listing) do
      theirs.update!(comped_indefinitely: true)
      profile.update!(enabled: true)
      create(:ticket_listing, organization: theirs, production: own_production, show: own_show, status: "on_sale")
    end

    it "lists the contracted date among its own, saying who sells it, in both layouts" do
      get page
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Holly at Home", "The Holly Problem")
      sold_by = doc.css("[data-sold-by]").map { |node| node.text.squish }.uniq
      expect(sold_by).to eq([ "Tickets from Stars and Garters" ])
      hrefs = doc.css("a").map { |a| a["href"].to_s }
      expect(hrefs).to include(a_string_starting_with("/tickets/#{TicketingProfile.for(venue).slug}/#{listing.slug}?utm_campaign=tp-#{theirs.id}"))
      expect(hrefs).to include("/tickets/#{profile.slug}/#{own_listing.slug}")

      profile.update!(box_office_layout: "posters")
      get page
      expect(doc.css("[data-sold-by]").map { |node| node.text.squish }.uniq).to eq([ "Tickets from Stars and Garters" ])

      profile.update!(contract_dates: false)
      get page
      expect(response.body).to include("Holly at Home")
      expect(doc.css("[data-sold-by]")).to be_empty
    end

    it "has the switch and the tick per show in its Landing page settings, and no page of settings apart" do
      post handle_signin_path, params: { email_address: user.email_address, password: user.password }
      post set_organization_path(id: theirs.id)

      get manage_ticket_page_path
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "page"))
      follow_redirect!
      expect(doc.at_css("[data-contract-dates]").text.squish).to include("The Holly Problem, sold by Stars and Garters")

      patch manage_ticketing_settings_page_path, params: { ticketing_profile: { welcome_line: "Home for the holidays" },
                                                           contract_dates: "1", listed_contract_ids: [ contract.id ], shown_contract_ids: [] }
      expect(profile.reload).to have_attributes(welcome_line: "Home for the holidays", contract_dates_left_off: [ contract.id ])
    end
  end

  # A course under contract is on the page too (Tim, 2026-12-06: "Add a card
  # with Register"): its open run, with the first session's date, the
  # price, and a button to the seller's sign-up page.
  describe "a course under contract" do
    let!(:course) { create(:production, organization: venue, production_type: "course", name: "Card Magic for Beginners") }
    let!(:course_contract) do
      create(:contract, :active, organization: venue, production: course, contractor: contractor,
                                 contractor_name: contractor.name, contractor_email: contractor.email)
    end
    let!(:offering) { create(:course_offering, production: course, contract: course_contract, title: "Card Magic for Beginners", price_cents: 4_500, capacity: 12) }
    let(:class_time) { 5.weeks.from_now.in_time_zone(venue.time_zone).change(hour: 13, min: 0) }
    let!(:class_session) { course.shows.create!(date_and_time: class_time, duration_minutes: 120, location: location, event_type: "class", course_offering: offering) }

    before { ContractConnections.request!(contract: course_contract, user: user, organization: theirs, new_production_name: "Card Magic for Beginners") }

    def sign_in(who)
      post handle_signin_path, params: { email_address: who.email_address, password: who.password }
      post set_organization_path(id: theirs.id)
    end

    it "has a card with Register that opens the seller's sign-up page, beside the shows" do
      get page
      expect(doc.css("[data-contract-card]").size).to eq(2)
      card = doc.at_css("[data-course-card]")
      expect(card.text.squish).to include("Card Magic for Beginners", "At Main room · Registration with Stars and Garters",
                                          class_time.strftime("%A, %B %-d"), "at 1:00 PM", "$47.17 per person", "Register")
      expect(card.text).not_to include("Starts")
      expect(card.at_css("[data-date-row] a")["href"]).to eq("/c/#{offering.short_code}")
      expect(response.body).to include("Tickets are sold, and registrations taken, by the organization named with each one.")

      # The early price is the price while it lasts, with the day it ends.
      offering.update!(own_prices: true)
      offering.price_periods.create!(name: "Early bird", price_cents: 3_900, ends_on: (class_time - 2.weeks).to_date)
      get page
      expect(doc.at_css("[data-course-card] [data-date-row]").text.squish)
        .to include("$40.99 per person through #{(class_time - 2.weeks).strftime('%A, %B %-d')}, then $47.17")

      # A second session makes the date the day it starts.
      course.shows.create!(date_and_time: class_time + 1.week, duration_minutes: 120, location: location, event_type: "class", course_offering: offering)
      get page
      expect(doc.at_css("[data-course-card] [data-date-row]").text.squish).to include("Starts #{class_time.strftime('%A, %B %-d')}")
    end

    it "keeps a full run with no Register, and drops a run that isn't open or has started" do
      offering.update!(capacity: 1)
      create(:course_registration, course_offering: offering, person: create(:person), amount_cents: 4_500)
      get page
      row = doc.at_css("[data-course-card] [data-date-row]")
      expect(row.text.squish).to include("Full", "See the course")
      expect(row.text).not_to include("Register")

      offering.update!(status: :closed)
      get page
      expect(doc.at_css("[data-course-card]")).to be_nil

      offering.update!(status: :open)
      travel_to(class_time + 1.hour) do
        get page
        expect(doc.at_css("[data-course-card]")).to be_nil
      end
    end

    it "can be left off the page with its own tick" do
      profile.update!(contract_dates_left_off: [ course_contract.id ])
      get page
      expect(doc.at_css("[data-course-card]")).to be_nil
      expect(doc.css("[data-contract-card]").size).to eq(1)
    end

    it "is the whole page for an organization whose only contract is a course's, from Courses and never Ticketing" do
      ContractConnection.find_by!(contract: contract).destroy!
      expect(ContractTicketPage.page?(theirs)).to be(true)
      expect(ContractTicketPage.tickets?(theirs)).to be(false)
      expect(OpenSections.from_others?(theirs, :ticketing)).to be(false)

      get page
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Registrations are taken by the organization named with each course.")

      sign_in(user)
      get manage_courses_with_you_path
      expect(doc.at_css("[data-your-ticket-page]").text.squish).to include("Your ticket page", "One address with every course you have under contract.", ShortLink.canonical_for!(TicketingProfile.find_by!(slug: "the-holly-problem")).short_path)
      get manage_ticket_page_path
      expect(response).to have_http_status(:ok)
      words = doc.tap { |one| one.css("script").remove }.text.squish
      expect(words).to include("every course you have under contract, each with a button to the organization that takes its registrations",
                               "Show courses under contract with other organizations", "Card Magic for Beginners, registration with Stars and Garters")
      expect(doc.css("a").map { |a| a["href"] }).to include(manage_courses_with_you_path)
      get manage_sold_elsewhere_path
      expect(response).to redirect_to(manage_path)
    end

    it "sits under the dates of a box office that exists" do
      theirs.update!(comped_indefinitely: true)
      profile.update!(enabled: true)
      get page
      section = doc.at_css("[data-contract-courses]")
      expect(section.text.squish).to include("Courses", "Card Magic for Beginners", "Registration with Stars and Garters", "Register")
      expect(section.at_css("[data-date-row] a")["href"]).to eq("/c/#{offering.short_code}")

      profile.update!(contract_dates: false)
      get page
      expect(doc.at_css("[data-contract-courses]")).to be_nil
    end
  end
end
