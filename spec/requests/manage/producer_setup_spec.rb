# frozen_string_literal: true

require "rails_helper"

# The first setup: what brings you here, your venue or organization, your
# first show, its tickets, and putting it on sale (FirstSetup; the screens Tim
# approved 2026-12-16).
RSpec.describe "The first setup", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:email) { "producer@example.com" }
  let(:user) { User.find_by(email_address: email) }
  let!(:venue) { create(:venue, name: "The Lincoln Lodge", address1: "2040 N Milwaukee Ave", city: "Chicago", state: "IL", postal_code: "60647") }
  let(:show) { { name: "Friday Night Laughs", genre: "standup", repeats: "weekly", first_date: "2027-01-08", last_date: "2027-03-26", time: "20:00", duration: "120" } }
  let(:tickets) { { mode: "cocoscout", fee_mode: "buyer", tiers: { "0" => { name: "General", price: "15", seats: "50" } } } }

  before { travel_to Time.zone.local(2026, 12, 16, 12) }
  after { travel_back }

  # Read again each time: the requests change them.
  def setup = FirstSetup.find_by(user: user)
  def organization = setup.organization
  def production = setup.production

  def choose(kind) = post(manage_producer_setup_who_path, params: { kind: kind })

  def as_venue
    choose "venue"
    post manage_producer_setup_organization_path, params: { name: "The Little Black Box", venue_id: venue.id }
  end

  def up_to_tickets
    as_venue
    post manage_producer_setup_first_show_path, params: { show: show }
  end

  def up_to_the_last_step
    up_to_tickets
    post manage_producer_setup_tickets_path, params: { tickets: tickets }
  end

  def start_pro!
    organization.update!(comped_until: 1.year.from_now)
    FirstSetup.pro_started!(organization.reload)
  end

  def page = Nokogiri::HTML(response.body)
  def statuses = TicketListing.where(show: production.shows).pluck(:status).uniq

  describe "the question" do
    before { complete_signup(email) }

    it "is where a new person who said nothing lands" do
      expect(response).to redirect_to(manage_producer_setup_path)
      follow_redirect!
      follow_redirect!
      expect(page.css("input[name=kind]").map { |choice| choice["value"] }).to eq(%w[venue producer performer])
    end

    it "sends a performer to My" do
      choose "performer"
      expect(response).to redirect_to(my_dashboard_path)
      expect(Organization.count).to eq(0)
    end

    it "leaves performing out for someone who came from a producing button" do
      get manage_producer_setup_path(from: "producer")
      follow_redirect!
      expect(page.css("input[name=kind]").map { |choice| choice["value"] }).to eq(%w[venue producer])
    end

    it "needs an answer" do
      choose "juggler"
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "a venue" do
    before { complete_signup(email) }

    it "makes the organization at the venue, in the venue's time zone, with its person as the owner and a manager" do
      as_venue
      expect(response).to redirect_to(manage_producer_setup_first_show_path)
      expect(organization).to have_attributes(name: "The Little Black Box", owner: user, time_zone: "Central Time (US & Canada)")
      expect(organization.organization_roles.find_by(user: user).company_role).to eq("manager")
      expect(organization.locations.map(&:venue)).to eq([ venue ])
    end

    it "adds a venue that isn't on CocoScout" do
      choose "venue"
      post manage_producer_setup_venue_path, params: { place: { name: "Harbor Room", address1: "12 Example St", city: "Brooklyn", state: "NY", postal_code: "11201" } }, as: :json
      answer = response.parsed_body
      expect(answer).to include("name" => "Harbor Room", "time_zone_words" => "Eastern Time")
      expect(Venue.where(name: "Harbor Room")).to be_empty

      post manage_producer_setup_organization_path, params: { name: "Harbor Room" }.merge(answer["fields"])
      expect(response).to redirect_to(manage_producer_setup_first_show_path)
      expect(organization.locations.sole.venue).to have_attributes(name: "Harbor Room", city: "Brooklyn")
      expect(organization.time_zone).to eq("Eastern Time (US & Canada)")
    end

    it "says what's missing, and makes nothing" do
      choose "venue"
      post manage_producer_setup_organization_path, params: { name: "" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Enter your organization&#39;s name.", "Choose your venue")
      expect(Organization.count).to eq(0)
    end

    it "changes the same organization when they go back" do
      as_venue
      expect { post manage_producer_setup_organization_path, params: { name: "Little Black Box", venue_id: venue.id } }.not_to change(Organization, :count)
      expect(organization.name).to eq("Little Black Box")
    end
  end

  describe "a producer" do
    before do
      complete_signup(email)
      choose "producer"
    end

    it "starts in the browser's time zone, then takes the venue of the show" do
      post manage_producer_setup_organization_path, params: { name: "Harbor Comedy", time_zone: "America/Los_Angeles" }
      expect(organization.time_zone).to eq("Pacific Time (US & Canada)")

      post manage_producer_setup_first_show_path, params: { show: show.merge(repeats: "once"), venue_id: venue.id }
      expect(organization.reload.time_zone).to eq("Central Time (US & Canada)")
      expect(production.shows.sole).to have_attributes(location: organization.locations.sole)
      expect(production.shows.sole.date_and_time.in_time_zone("Central Time (US & Canada)")).to eq(Time.find_zone("Central Time (US & Canada)").local(2027, 1, 8, 20))
    end

    it "uses one name for someone with one show" do
      post manage_producer_setup_organization_path, params: { name: "Friday Night Laughs", show_name_too: "1" }
      get manage_producer_setup_first_show_path
      expect(page.at_css("#show_name")["value"]).to eq("Friday Night Laughs")
    end

    it "needs a venue for the show" do
      post manage_producer_setup_organization_path, params: { name: "Harbor Comedy" }
      post manage_producer_setup_first_show_path, params: { show: show }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Choose the venue, or add it.")
      expect(Production.count).to eq(0)
    end
  end

  describe "the first show" do
    before do
      complete_signup(email)
      as_venue
    end

    it "makes every week's date, at the hour entered on both sides of the clock change" do
      post manage_producer_setup_first_show_path, params: { show: show }
      expect(response).to redirect_to(manage_producer_setup_tickets_path)
      times = production.shows.map { |date| date.date_and_time.in_time_zone(organization.time_zone) }.sort
      expect(times.size).to eq(12)
      expect(times.map { |time| [ time.wday, time.hour ] }.uniq).to eq([ [ 5, 20 ] ])
      expect(times.last.to_date).to eq(Date.new(2027, 3, 26))
      expect(production.genre).to eq("standup")
    end

    it "remakes the dates when they change them" do
      post manage_producer_setup_first_show_path, params: { show: show }
      post manage_producer_setup_first_show_path, params: { show: show.merge(repeats: "once", first_date: "2027-02-06") }
      expect(Production.count).to eq(1)
      expect(production.shows.reload.sole.date_and_time.in_time_zone(organization.time_zone).to_date).to eq(Date.new(2027, 2, 6))
    end

    it "says what's missing, keeping what was entered" do
      post manage_producer_setup_first_show_path, params: { show: show.merge(genre: "", first_date: "") }
      expect(response).to have_http_status(:unprocessable_content)
      expect(page.at_css("#show_name")["value"]).to eq("Friday Night Laughs")
      expect(response.body).to include("Choose the kind of show.", "Choose the first date.")
      expect(Production.count).to eq(0)
    end

    it "can wait: the organization stays, and Manage opens on it" do
      delete manage_producer_setup_later_path
      expect(response).to redirect_to(manage_path)
      expect(organization).to be_present
    end
  end

  describe "tickets" do
    before do
      complete_signup(email)
      up_to_tickets
    end

    it "saves the types and puts nothing on sale" do
      post manage_producer_setup_tickets_path, params: { tickets: tickets }
      expect(response).to redirect_to(manage_producer_setup_ticket_page_path)
      expect(production.tickets_mode).to eq("cocoscout")
      expect(production.production_ticketing).not_to be_enabled
      expect(setup.tiers.map { |tier| [ tier.name, tier.price_cents, tier.quantity ] }).to eq([ [ "General", 1500, 50 ] ])
      expect(statuses).to eq([ "draft" ])
      expect(organization.ticketing_profile&.enabled?).to be_falsey
    end

    it "needs a price and seats" do
      post manage_producer_setup_tickets_path, params: { tickets: tickets.merge(tiers: { "0" => { name: "General", price: "", seats: "50" } }) }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Enter a price for each ticket type.")
    end

    it "says what a buyer pays and what they receive" do
      get manage_producer_setup_price_path(price: "15", fee_mode: "buyer")
      expect(response.parsed_body).to include("pays" => "$16.27", "receives" => "$15.00", "free" => false)
      get manage_producer_setup_price_path(price: "0", fee_mode: "buyer")
      expect(response.parsed_body).to include("free" => true)
    end

    it "finishes for a show sold somewhere else, or with no tickets" do
      post manage_producer_setup_tickets_path, params: { tickets: { mode: "elsewhere", url: "https://tickets.example.com/laughs" } }
      expect(production).to have_attributes(tickets_mode: "elsewhere", tickets_url: "https://tickets.example.com/laughs")
      expect(setup).not_to be_open
      expect(user.reload.guide_active?(:production_next_steps)).to be(true)
    end

    it "says taxes and a seating chart come after" do
      get manage_producer_setup_tickets_path
      expect(response.body).to include("you can add your sales tax once the show is set up", "you can draw your seating chart then, too")
    end
  end

  describe "putting it on sale" do
    before do
      complete_signup(email)
      up_to_the_last_step
    end

    it "says what they pay, when, and that nothing is charged today" do
      get manage_producer_setup_ticket_page_path
      expect(response.body).to include("Put Friday Night Laughs on sale", "Every Friday at 8:00 PM, from January 8 to March 26, 2027, at The Lincoln Lodge.",
                                       "General tickets cost a buyer $16.27, with every fee included.", "Nothing is charged today.",
                                       "Your first bill comes on January 1, 2027. It will be $14.97, for December 16 to 31.")
      expect(response.body).not_to include("Stripe")
    end

    it "shows the page the way buyers will see it, to its managers only, stopping before checkout" do
      get manage_producer_setup_ticket_page_path
      preview = page.css("a").find { |link| link.text.include?("Preview") }["href"]

      get preview
      expect(response).to have_http_status(:ok)
      expect(page.at_css("[data-setup-preview]").text).to include("This is a preview that only you can see.")
      expect(page.at_css("[data-setup-preview] a")["href"]).to eq(manage_producer_setup_ticket_page_path)
      expect(page.at_css("form[data-controller~='ticket-preview']")["data-action"]).to include("submit->ticket-preview#stop")
      expect(response.body).to include("$16.27")

      reset!
      get preview
      expect(response).to have_http_status(:not_found)
    end

    it "refuses a checkout on a date that isn't on sale, whatever the page does" do
      listing = setup.first_listing
      tier = setup.tiers.first
      post tickets_start_checkout_path(org: TicketingProfile.for(organization).slug, event: listing.slug), params: { quantities: { tier.id => 1 } }
      expect(TicketOrder.count).to eq(0)
    end

    it "goes to the payment page, and stays off sale until it's paid" do
      allow(Stripe::Customer).to receive(:create).and_return(double(id: "cus_1"))
      expect(Stripe::Checkout::Session).to receive(:create).with(hash_including(mode: "setup", cancel_url: a_string_including("payment=left"))).and_return(double(url: "https://pay.example.com/1"))
      post manage_producer_setup_put_on_sale_path, params: { interval: "month" }
      expect(response).to redirect_to("https://pay.example.com/1")
      expect(statuses).to eq([ "draft" ])

      start_pro!
      expect(statuses).to eq([ "on_sale" ])
      expect(organization.ticketing_profile.reload).to have_attributes(enabled: true, support_email: email)
      expect(setup).not_to be_open

      get manage_producer_setup_on_sale_path
      expect(response.body).to include("Friday Night Laughs is on sale", "Set up sales tax", "No tax is charged until you do.")
    end

    it "puts it on sale once, however many times Pro is confirmed" do
      setup.update!(sale_requested_at: Time.current)
      start_pro!
      TicketListing.where(show: production.shows).first.update!(status: "closed")
      FirstSetup.pro_started!(organization)
      expect(TicketListing.where(show: production.shows).pluck(:status)).to include("closed")
    end

    it "stays off sale when they left the payment page and Pro starts another way" do
      setup.update!(sale_requested_at: Time.current)
      get manage_producer_setup_ticket_page_path(payment: "left")
      expect(response.body).to include("Nothing was charged, and everything you entered is saved.")
      start_pro!
      expect(statuses).to eq([ "draft" ])
    end

    it "needs no payment page for an organization already on Pro" do
      organization.update!(comped_until: 1.year.from_now)
      post manage_producer_setup_put_on_sale_path
      expect(response).to redirect_to(manage_producer_setup_on_sale_path)
      expect(statuses).to eq([ "on_sale" ])
    end

    it "waits on Ticketing when they choose Not yet" do
      delete manage_producer_setup_later_path
      expect(response).to redirect_to(manage_ticketing_path)
      follow_redirect!
      expect(page.at_css("[data-waiting-to-sell]").text).to include("Get Friday Night Laughs on sale", "General tickets are $15.00, with 50 seats on each date.", "Not on sale")
      expect(page.at_css("[data-waiting-to-sell] a[href='#{manage_producer_setup_ticket_page_path}']")).to be_present
    end

    it "asks for new dates when every date has passed" do
      travel_to Time.zone.local(2027, 4, 2, 12)
      post handle_signin_path, params: signup_params(email_address: email)
      post handle_signin_path, params: { step: "code", code: emailed_code_for(email) }
      get manage_ticketing_path
      expect(response.body).to include("Every date of this show has passed", "Choose dates")
    end
  end

  describe "who gets in" do
    it "needs someone signed in" do
      get manage_producer_setup_path
      expect(response).to redirect_to(signin_path)
    end

    it "sends someone who already runs an organization to Manage" do
      complete_signup(email)
      org = create(:organization, owner: user)
      create(:organization_role, :manager, user: user, organization: org)
      get manage_producer_setup_path
      expect(response).to redirect_to(manage_path)
      expect { post manage_producer_setup_organization_path, params: { name: "Another", venue_id: venue.id } }.not_to change(Organization, :count)
    end

    it "opens for someone with no organization who goes to Manage" do
      complete_signup(email)
      get select_organization_path
      expect(response).to redirect_to(manage_producer_setup_path)
    end

    it "lands on My after I'll do this later with nothing made" do
      complete_signup(email)
      choose "venue"
      delete manage_producer_setup_later_path
      expect(response).to redirect_to(my_dashboard_path)
    end
  end
end
