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
      expect(row.text.squish).to include(night.strftime("%A, %B %-d"), "at 8:00 PM", "from $", "Buy tickets")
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
      expect(row).not_to include("Buy tickets")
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
  end
end
