# frozen_string_literal: true

require "rails_helper"

# Pay what you can, as a manager sets it (Tim, 2026-12-19): the box office
# allows it in Fees and taxes (off by default, amounts $10, $20, and $30);
# a production chooses its way, and its dates that follow switch with it
# unless they've sold; a date can override and choose the other way; the
# Pay what you can box holds the minimum, the amounts, and the seats.
RSpec.describe "Pay what you can settings", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Lakeview Repertory", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "lakeview-rep") } }
  let(:production) { create(:production, organization: org, name: "Hamlet in the Park") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true) }
  let!(:general) { setup.ticket_tiers.create!(name: "General", price_cents: 2_500, quantity: 80, position: 0) }
  let!(:first_show) { create(:show, production: production, date_and_time: 10.days.from_now.change(hour: 19)) }
  let!(:second_show) { create(:show, production: production, date_and_time: 11.days.from_now.change(hour: 19)) }
  let(:tickets_url) { manage_update_production_ticketing_path(production, section: "tickets") }

  def doc = Nokogiri::HTML(response.body)
  def listing_for(show) = TicketListing.find_by!(show: show)

  before do
    ProductionTicketingDates.sync!(setup)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
  end

  describe "the box office" do
    it "is off by default, and switching it on keeps the amounts typed" do
      expect(profile.reload.pwyc_enabled).to be(false)
      get manage_ticketing_settings_section_path(section: "tax")
      card = doc.at_css("[data-settings-card='pricing']")
      expect(card.text.squish).to include("How tickets can be priced", "Fixed price", "Pay what you can")
      expect(card.at_css("#ticketing_profile_pwyc_enabled")["checked"]).to be_nil

      patch manage_ticketing_settings_pricing_path, params: { ticketing_profile: { pwyc_enabled: "1", pwyc_amounts: [ "5", "15", "", "40" ], pwyc_another_amount: "0" } }
      expect(flash[:notice]).to eq("Saved. Productions and dates can choose Pay what you can, from $5, $15, and $40.")
      expect(profile.reload).to have_attributes(pwyc_enabled: true, pwyc_amounts: [ 500, 1_500, 4_000 ], pwyc_another_amount: false)
    end

    it "can't be switched off while a production uses it" do
      profile.update!(pwyc_enabled: true)
      patch tickets_url, params: { pricing_way: "pay_what_you_can" }

      patch manage_ticketing_settings_pricing_path, params: { ticketing_profile: { pwyc_enabled: "0" } }
      follow_redirect!
      window = Nokogiri::HTML(response.body).at_css("#pwyc-in-use")
      expect(window.text.squish).to include("Change these productions and dates to a fixed price first. Pay what you can can't be switched off while they use it.")
      expect(window.css("[data-pwyc-in-use] li").map { |li| li.text.squish }).to eq([ "Hamlet in the Park" ])
      expect(profile.reload.pwyc_enabled).to be(true)
    end
  end

  describe "a production" do
    it "shows no choice of way until the box office allows it" do
      get manage_edit_production_ticketing_path(production, section: "tickets")
      expect(doc.at_css("[data-settings-card='pricing-way']")).to be_nil

      profile.update!(pwyc_enabled: true)
      get manage_edit_production_ticketing_path(production, section: "tickets")
      expect(doc.at_css("[data-settings-card='pricing-way']").text.squish).to include("How tickets are priced", "Fixed price", "Pay what you can")
      expect(doc.at_css("[data-pricing-card='fixed'][data-chosen]")).to be_present
    end

    it "refuses Pay what you can when the box office doesn't allow it" do
      patch tickets_url, params: { pricing_way: "pay_what_you_can" }
      expect(flash[:alert]).to include("Your box office doesn't allow Pay what you can.")
      expect(setup.ticket_tiers.pay_what_you_can).to be_empty
    end

    it "switches its dates, puts the ticket types away, and brings them back" do
      profile.update!(pwyc_enabled: true)
      patch tickets_url, params: { pricing_way: "pay_what_you_can" }
      expect(flash[:notice]).to eq("Saved. Hamlet in the Park is priced Pay what you can.")

      expect(setup.ticket_tiers.active.map(&:name)).to eq([ "Pay what you can" ])
      expect(general.reload.put_away).to be(true)
      expect(listing_for(first_show).ticket_tiers.active.map(&:pricing)).to eq([ "pay_what_you_can" ])

      get manage_edit_production_ticketing_path(production, section: "tickets")
      expect(doc.at_css("[data-settings-card='pay-what-you-can']").text.squish).to include("Require a minimum amount", "Override your box office's amounts for Hamlet in the Park")

      patch tickets_url, params: { pricing_way: "fixed" }
      expect(setup.ticket_tiers.active.map(&:name)).to eq([ "General" ])
      expect(listing_for(second_show).ticket_tiers.active.map(&:name)).to eq([ "General" ])
    end

    it "leaves a date that has sold on its way, and names it in the window" do
      profile.update!(pwyc_enabled: true)
      sold = listing_for(first_show)
      order = sold.ticket_orders.create!(organization: org, buyer_name: "Ari", buyer_email: "ari@example.com", status: "paid", channel: "online", fee_mode: "buyer")
      order.tickets.create!(ticket_listing: sold, ticket_tier: sold.ticket_tiers.first, price_cents: 2_500, status: "valid")

      get manage_edit_production_ticketing_path(production, section: "tickets")
      expect(response.body).to include("These dates have sold tickets, so they keep their fixed prices:")

      patch tickets_url, params: { pricing_way: "pay_what_you_can" }
      expect(flash[:notice]).to eq("Saved. Hamlet in the Park is priced Pay what you can. 1 date that has sold keeps its own way.")
      expect(sold.reload.inherits_tiers).to be(false)
      expect(sold.ticket_tiers.active.map(&:name)).to eq([ "General" ])
      expect(listing_for(second_show).ticket_tiers.active.map(&:pricing)).to eq([ "pay_what_you_can" ])
    end

    it "saves the box: a minimum of a dollar or more, its own amounts, and the seats" do
      profile.update!(pwyc_enabled: true)
      patch tickets_url, params: { pricing_way: "pay_what_you_can" }

      patch tickets_url, params: { pwyc_box: "1", pwyc: { minimum_on: "1", minimum: "0.50" } }
      expect(flash[:alert]).to eq("Enter a minimum amount of at least $1.00, or turn off the minimum.")

      patch tickets_url, params: { pwyc_box: "1", pwyc: { minimum_on: "1", minimum: "5", own_pwyc_amounts: "1", pwyc_amounts: [ "8", "12" ], pwyc_another_amount: "1",
                                                         quantity: "60", sells_at: "online", description: "Pay what works for you." } }
      expect(flash[:notice]).to eq("Saved. Pay what you can, from $5.00.")
      tier = setup.ticket_tiers.active.first
      expect(tier).to have_attributes(price_cents: 500, quantity: 60, sells_at: "online", description: "Pay what works for you.")
      expect(setup.reload.pwyc_amounts).to eq([ 800, 1_200 ])
      expect(listing_for(first_show).ticket_tiers.active.first).to have_attributes(price_cents: 500, quantity: 60)
      expect(PricingOptions.for(listing_for(first_show)).amounts).to eq([ 800, 1_200 ])
    end
  end

  describe "a date" do
    let(:listing) { listing_for(first_show) }
    let(:date_url) { manage_ticket_listing_path(listing) }

    before { profile.update!(pwyc_enabled: true) }

    it "overrides its production and chooses Pay what you can" do
      patch date_url, params: { section: "tickets", ticket_listing: { own_prices: "1", pricing_way: "pay_what_you_can" } }
      expect(flash[:notice]).to eq("Saved. This date is priced Pay what you can.")
      expect(listing.reload.inherits_tiers).to be(false)
      expect(listing.ticket_tiers.active.map(&:pricing)).to eq([ "pay_what_you_can" ])
      expect(listing_for(second_show).ticket_tiers.active.map(&:name)).to eq([ "General" ])

      get manage_edit_ticket_listing_path(listing, section: "tickets")
      expect(doc.at_css("[data-settings-card='pay-what-you-can']").text.squish).to include("For this date only.", "Override your box office's amounts for this date")

      patch date_url, params: { section: "tickets", pwyc_box: "1", pwyc: { minimum_on: "0", own_pwyc_amounts: "0", quantity: "" } }
      expect(flash[:notice]).to eq("Saved. Pay what you can.")
    end

    it "can't change its way once it has sold" do
      patch date_url, params: { section: "tickets", ticket_listing: { own_prices: "1" } }
      order = listing.ticket_orders.create!(organization: org, buyer_name: "Ari", buyer_email: "ari@example.com", status: "paid", channel: "online", fee_mode: "buyer")
      order.tickets.create!(ticket_listing: listing, ticket_tier: listing.ticket_tiers.first, price_cents: 2_500, status: "valid")

      patch date_url, params: { section: "tickets", ticket_listing: { own_prices: "1", pricing_way: "pay_what_you_can" } }
      expect(flash[:alert]).to eq("This date has sold tickets, so it keeps the way it's priced.")
      expect(listing.reload.ticket_tiers.active.map(&:name)).to eq([ "General" ])
    end
  end

  describe "the Tickets question on a new production" do
    let(:fresh) { create(:production, organization: org, name: "Community Night") }
    let!(:night) { create(:show, production: fresh, date_and_time: 12.days.from_now.change(hour: 19)) }

    it "asks how they are priced once the box office allows it, and sells one Pay what you can ticket" do
      profile.update!(pwyc_enabled: true)
      patch manage_production_tickets_path(fresh), params: { tickets: { mode: "cocoscout", pricing: "pay_what_you_can", pwyc_minimum_on: "1", pwyc_minimum: "0.25" } }
      expect(flash[:alert]).to eq("Enter a minimum amount of at least $1.00, or turn off the minimum.")
      get manage_path

      patch manage_production_tickets_path(fresh), params: { tickets: { mode: "cocoscout", pricing: "pay_what_you_can", pwyc_minimum_on: "1", pwyc_minimum: "5", pwyc_quantity: "90" } }
      expect(flash[:alert]).to be_nil
      live = fresh.reload.production_ticketing.ticket_tiers.select(&:live?)
      expect(live.map { |t| [ t.name, t.pricing, t.price_cents, t.quantity ] }).to eq([ [ "Pay what you can", "pay_what_you_can", 500, 90 ] ])
      expect(TicketTier.words_with_price(live.first)).to eq("Pay what you can, from $5.00")
    end
  end
end
