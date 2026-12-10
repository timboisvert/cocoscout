# frozen_string_literal: true

require "rails_helper"

# Credit passes in the browser: the pass page, paying for it (no seats, so the
# checkout is the purchase itself), the holder's page where credits become
# tickets, and the manager's editor.
RSpec.describe "Credit passes", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:superadmin) { create(:user, email_address: "boisvert@gmail.com", password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: superadmin) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Twilight") }
  let!(:listing) { TicketListing.create!(show: create(:show, production: production, date_and_time: 8.days.from_now.change(hour: 19)), status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }
  let!(:pass) do
    org.ticket_passes.create!(name: "Twilight Punch Card", kind: "punch_card", price_cents: 6_000, credits: 5, ends_on: 40.days.from_now.to_date,
                              status: "on_sale", coverages_attributes: [ { production_id: production.id } ])
  end

  it "sells the pass, pays for it, and turns credits into tickets on the holder's page" do
    get tickets_pass_path(org: "starsandgarters", pass: pass.slug)
    expect(response.body).to include("Punch card", "5 admissions", "Twilight")

    post tickets_pass_checkout_path(org: "starsandgarters", pass: pass.slug), params: { quantity: 1 }
    purchase = TicketPurchase.order(:id).last
    expect(response).to redirect_to(tickets_pass_purchase_path(token: purchase.token))
    follow_redirect!
    expect(response.body).to include("1 × Twilight Punch Card", "Pay #{ActiveSupport::NumberHelper.number_to_currency(purchase.total_cents / 100.0)}")

    intent = Stripe::PaymentIntent.construct_from(id: "pi_cp", client_secret: "pi_cp_secret", amount: purchase.total_cents, status: "succeeded",
                                                  latest_charge: { id: "ch_cp", balance_transaction: { fee: 200 } })
    allow(Stripe::PaymentIntent).to receive(:create).and_return(intent)
    allow(Stripe::PaymentIntent).to receive(:retrieve).and_return(intent)
    travel 5.seconds do
      post tickets_pass_purchase_pay_path(token: purchase.token), params: { buyer_name: "Bella Swan", buyer_email: "bella@example.com" }, as: :json
    end
    expect(response.parsed_body).to eq("client_secret" => "pi_cp_secret")

    get tickets_pass_purchase_done_path(token: purchase.token)
    holding = purchase.ticket_pass_holdings.first.reload
    expect(response).to redirect_to(tickets_pass_holding_path(token: holding.token))
    expect(holding.status).to eq("active")

    follow_redirect!
    expect(response.body).to include("5 credits", listing.display_title)

    post tickets_pass_holding_use_path(token: holding.token), params: { listing_id: listing.id, people: 2 }
    order = TicketOrder.order(:id).last
    expect(response).to redirect_to(tickets_order_path(token: order.token))
    expect(order.tickets.count).to eq(2)
  end

  # CI has no Stripe publishable key: the page must still render for a buyer,
  # and only a superadmin reads why payments are off (this was failing CI).
  it "renders the pass checkout without a publishable key, telling only a superadmin why" do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("STRIPE_PUBLISHABLE_KEY").and_return(nil)
    allow(Rails.application.credentials).to receive(:dig).and_call_original
    allow(Rails.application.credentials).to receive(:dig).with(:stripe, :publishable_key).and_return(nil)
    allow(Rails.env).to receive(:development?).and_return(false)

    purchase = TicketPassCredits.start!(pass: pass, quantity: 1)
    get tickets_pass_purchase_path(token: purchase.token)
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("publishable key isn't set")

    post handle_signin_path, params: { email_address: superadmin.email_address, password: password }
    get tickets_pass_purchase_path(token: purchase.token)
    expect(response.body).to include("publishable key isn't set")
  end

  it "keeps another organization's show off a holder's page" do
    holding = TicketPassCredits.start!(pass: pass, quantity: 1).ticket_pass_holdings.first
    TicketPassCredits.settle!(holding, paid_at: Time.current)
    theirs = create(:ticket_listing)

    post tickets_pass_holding_use_path(token: holding.token), params: { listing_id: theirs.id }
    expect(response).to have_http_status(:not_found)
  end

  describe "managing them" do
    before do
      create(:organization_role, :manager, user: superadmin, organization: org)
      post handle_signin_path, params: { email_address: superadmin.email_address, password: password }
      get manage_path
    end

    it "finds a pass holder at the door and checks them in on a credit" do
      open_every_door!
      holding = TicketPassCredits.start!(pass: pass, quantity: 1).ticket_pass_holdings.first
      holding.update!(holder_name: "Bella Swan", holder_email: "bella@example.com")
      TicketPassCredits.settle!(holding, paid_at: Time.current)

      # The door page's filter box asks for pass holders, since they aren't
      # on its list.
      get door_path(listing)
      expect(response.body).to include(door_search_path(listing, passes_only: 1).gsub("&", "&amp;"))
      get door_search_path(listing, q: "bella", passes_only: 1)
      expect(response.body).to include("Pass holders", "Bella Swan", "5 credits left")
      expect(response.body).not_to include("Nobody matching")

      get door_search_path(listing, q: "bella")
      expect(response.body).to include("Pass holders", "Bella Swan", "5 credits left")

      post door_use_pass_path(listing), params: { holding_id: holding.id, people: 2 }
      expect(response).to redirect_to(door_path(listing))
      expect(flash[:notice]).to eq("Bella Swan: 2 tickets from their pass, checked in.")
      expect(holding.tickets.pluck(:status).uniq).to eq([ "checked_in" ])
      expect(holding.credits_left).to eq(3)
    end

    it "refunds an unused pass from the pass's page" do
      allow(Stripe::Refund).to receive(:create).and_return(double("refund", id: "re_page"))
      holding = TicketPassCredits.start!(pass: pass, quantity: 1).ticket_pass_holdings.first
      holding.update!(holder_name: "Bella Swan", holder_email: "bella@example.com")
      holding.ticket_purchase.update!(stripe_payment_intent_id: "pi_page")
      TicketPassCredits.settle!(holding, paid_at: Time.current)

      get manage_ticket_pass_path(pass)
      expect(response.body).to include("Refund this pass?")

      post manage_ticket_pass_holding_refund_path(pass, holding.id)
      expect(response).to redirect_to(manage_ticket_pass_path(pass))
      expect(flash[:notice]).to start_with("Refunded $")
      expect(holding.reload.status).to eq("canceled")
    end

    it "builds a season pass covering a production, and lists who has one" do
      post manage_ticket_passes_path, params: { ticket_pass: {
        name: "Twilight Season", kind: "season", price: "80", credits: "4", ends_on: 60.days.from_now.to_date.iso8601, status: "on_sale",
        coverages_attributes: { "0" => { production_id: production.id, tier_name: "General" } }
      } }
      season = org.ticket_passes.find_by(name: "Twilight Season")
      expect(response).to redirect_to(manage_ticket_pass_path(season))
      expect(season.coverages.pluck(:production_id)).to eq([ production.id ])

      get manage_ticket_pass_path(season)
      expect(response.body).to include("Who has it", "Season passes", "$20.00 a credit")
      get manage_ticket_programs_path
      expect(response.body).to include("A seat at up to 4 shows")
    end
  end
end
