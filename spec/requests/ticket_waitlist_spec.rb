# frozen_string_literal: true

require "rails_helper"

# The waitlist (advanced ticketing plan §7b, V1.4 step 2): a sold-out date
# takes names when its waitlist rules say so (the Box office's, a
# production's own, or the date's own); returned seats go to the first party
# they fit, to everyone waiting at once, or to whoever the box office
# chooses; the box office sees the line and can write to it.
RSpec.describe "Ticket waitlist", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true, slug: "starsandgarters") } }
  let(:production) { create(:production, organization: org, name: "Boylesque") }
  let!(:setup) { ProductionTicketing.create!(production: production, organization: org, enabled: true, waitlist_rules: { "enabled" => true, "way" => "order", "hold_minutes" => 30 }) }
  let(:listing) { TicketListing.create!(show: create(:show, production: production, date_and_time: 6.days.from_now.change(hour: 19)), status: "on_sale") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_500, quantity: 2) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }

  before { allow(Stripe::Refund).to receive(:create).and_return(double("refund", id: "re_wait")) }

  def buy(count)
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => count.to_s })
    order.update!(buyer_name: "First Buyer", buyer_email: "first@example.com")
    TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_#{SecureRandom.hex(3)}")
    order.reload
  end

  def join(name, email, quantity = 1)
    post tickets_join_waitlist_path(org: "starsandgarters", event: listing.slug), params: { name: name, email: email, quantity: quantity }
    TicketWaitlistEntry.find_by!(email: email)
  end

  it "takes names only when the date is sold out and the production's waitlist is on" do
    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response.body).not_to include("Join the waitlist")

    buy(2)
    expect(listing.inventory.sold_out?).to be(true)
    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response.body).to include("Join the waitlist", "Leave your name. If seats come back, we will email you and hold them for 30 minutes.", "How many are you?")
    expect(response.body).not_to include("Only if we can sit together")
    expect(Ticketing::ListingPayload.for(listing)[:waitlist]).to be(true)

    setup.update!(waitlist_rules: { "enabled" => false })
    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response.body).not_to include("Join the waitlist")
    post tickets_join_waitlist_path(org: "starsandgarters", event: listing.slug), params: { name: "Late Larry", email: "larry@example.com" }
    expect(response).to redirect_to(tickets_event_path(org: "starsandgarters", event: listing.slug))
    expect(flash[:alert]).to include("isn't taking a waitlist")
    expect(TicketWaitlistEntry.count).to eq(0)
  end

  it "puts a party on the list, emails them, shows their place, and lets them leave" do
    buy(2)
    perform_enqueued_jobs do
      entry = join("Avery Waits", "avery@example.com", 2)
      expect(response).to redirect_to(tickets_waitlist_path(token: entry.token))
      expect(entry).to have_attributes(status: "waiting", quantity: 2, position: 1, organization_id: org.id)
    end
    joined = ActionMailer::Base.deliveries.last
    expect(joined.to).to eq([ "avery@example.com" ])
    expect(joined.subject).to eq("You're on the list for Boylesque")

    # Same email twice is one place in line.
    post tickets_join_waitlist_path(org: "starsandgarters", event: listing.slug), params: { name: "Avery Again", email: "avery@example.com" }
    expect(flash[:alert]).to be_present
    expect(TicketWaitlistEntry.count).to eq(1)

    entry = TicketWaitlistEntry.first
    get tickets_waitlist_path(token: entry.token)
    expect(response.body).to include("You're on the waitlist", "2 tickets", "first in line", "Leave the list")

    delete tickets_waitlist_path(token: entry.token)
    expect(entry.reload.status).to eq("removed")
    follow_redirect!
    expect(response.body).to include("You've left the list")
  end

  it "offers returned seats to the first party they fit, holds them 30 minutes, and marks the sale when they pay" do
    paid = buy(2)
    big = join("Big Party", "big@example.com", 3)
    pair = join("Pat Pair", "pat@example.com", 2)
    one = join("Solo Sam", "sam@example.com", 1)

    perform_enqueued_jobs do
      TicketOrderRefund.issue!(paid.reload, ticket_ids: [ paid.tickets.first.id ])
    end
    # One seat came back: the three-seat and two-seat parties keep waiting; the single gets it.
    expect(big.reload.status).to eq("waiting")
    expect(pair.reload.status).to eq("waiting")
    expect(one.reload.status).to eq("offered")
    offer = one.offer_order
    expect(offer).to have_attributes(buyer_email: "sam@example.com", waitlist_offer: true, status: "pending")
    expect(offer.expires_at).to be_within(2.minutes).of(30.minutes.from_now)
    expect(offer.tickets.count).to eq(1)
    expect(listing.inventory.sold_out?).to be(true)

    offer_mail = ActionMailer::Base.deliveries.find { |m| m.to == [ "sam@example.com" ] && m.subject.match?(/seat|held|yours/i) }
    expect(offer_mail).to be_present
    expect(offer_mail.body.encoded).to include(tickets_checkout_path(token: offer.token))

    get tickets_waitlist_path(token: one.token)
    expect(response.body).to include("Seats are held for you", "Purchase your tickets")

    TicketPurchaseSettlement.settle!(offer.ticket_purchase, payment_intent_id: "pi_waitlist")
    expect(one.reload.status).to eq("bought")
    expect(BooksReconciliation.check(org)).to eq([])
  end

  it "passes a lapsed offer to the next party" do
    paid = buy(2)
    first = join("First Up", "first-up@example.com", 1)
    second = join("Second Up", "second@example.com", 1)
    perform_enqueued_jobs { TicketOrderRefund.issue!(paid.reload, ticket_ids: [ paid.tickets.first.id ]) }
    expect(first.reload.status).to eq("offered")
    expect(second.reload.status).to eq("waiting")

    travel 31.minutes do
      perform_enqueued_jobs { WaitlistOfferJob.perform_later }
    end
    expect(first.reload.status).to eq("missed")
    expect(second.reload.status).to eq("offered")
    expect(second.offer_order.tickets.count).to eq(1)
    missed_mail = ActionMailer::Base.deliveries.find { |m| m.to == [ "first-up@example.com" ] && m.subject != ActionMailer::Base.deliveries.first.subject }
    expect(missed_mail).to be_present
  end

  it "shows the box office the line, sends a note with a preview first, and takes someone off" do
    buy(2)
    avery = join("Avery Waits", "avery@example.com", 2)
    join("Blake Behind", "blake@example.com", 1)

    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    get manage_ticket_listing_path(listing)
    expect(response.body).to include("Waitlist", "2 parties waiting")

    get manage_ticket_listing_waitlist_path(listing)
    expect(response).to have_http_status(:ok)
    line = Nokogiri::HTML(response.body).at_css("[data-waitlist-line]").text.squish
    expect(line).to include("The line", "Avery Waits · party of 2", "Next in line, when 2 seats come back at once", "Blake Behind · party of 1", "Next for a single seat", "Add someone")
    expect(response.body).to include("2 parties, 3 seats", "No seats are held", "How this line works", "This date takes names when it sells out",
                                     "An offer is held for 30 minutes", "Email the line", "Offer free seats now", "waitlist-note", "{{first_name}}")
    expect(response.body).not_to include("Another date has room")

    # The box office adds someone who phoned.
    perform_enqueued_jobs { post manage_ticket_listing_waitlist_add_path(listing), params: { name: "Casey Called", email: "casey@example.com", quantity: 4 } }
    casey = TicketWaitlistEntry.find_by!(email: "casey@example.com")
    expect(casey).to have_attributes(status: "waiting", quantity: 4, position: 3)
    expect(ActionMailer::Base.deliveries.last.to).to eq([ "casey@example.com" ])
    expect(flash[:notice]).to include("Casey Called is on the line")
    get manage_ticket_listing_waitlist_path(listing)
    expect(response.body).to include("Waiting for 4 seats to come back at once")

    # Another date of the production with seats is named, and the draft says so.
    other = TicketListing.create!(show: create(:show, production: production, date_and_time: 7.days.from_now.change(hour: 19)), status: "on_sale")
    other.ticket_tiers.create!(name: "General", price_cents: 2_500, quantity: 22)
    get manage_ticket_listing_waitlist_path(listing)
    expect(response.body).to include("Another date has room", "has 22 seats left", "Email the line about it", tickets_event_path(org: "starsandgarters", event: other.slug))
    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response.body).to include("Or see #{other.show.date_and_time.strftime('%A, %B %-d')}")

    perform_enqueued_jobs do
      post manage_ticket_listing_waitlist_note_path(listing), params: { person_ids: [ avery.id ], subject: "More seats for {{first_name}}", body: "<p>Hi {{first_name}}, we added a late show.</p>" }
    end
    expect(response).to redirect_to(manage_ticket_listing_waitlist_path(listing))
    note = ActionMailer::Base.deliveries.last
    expect(note.to).to eq([ "avery@example.com" ])
    expect(note.subject).to eq("More seats for Avery")
    expect(note.body.encoded).to include("Hi Avery, we added a late show.")

    # Nothing free: offering now says so.
    post manage_ticket_listing_waitlist_offer_path(listing)
    expect(flash[:notice]).to include("No seats are free")

    delete manage_ticket_listing_waitlist_entry_path(listing, avery)
    expect(avery.reload.status).to eq("removed")
    expect(flash[:notice]).to include("Avery Waits is off the line")

    # A date with seats to sell has no line to join.
    listing.ticket_tiers.first.update!(quantity: 10)
    post manage_ticket_listing_waitlist_add_path(listing), params: { name: "Dee Early", email: "dee@example.com", quantity: 1 }
    expect(flash[:alert]).to include("still has seats for sale")
    expect(TicketWaitlistEntry.where(email: "dee@example.com")).to be_empty
  end

  it "shows the clock on an offer and what it brought in" do
    paid = buy(2)
    one = join("Avery Waits", "avery@example.com", 1)
    perform_enqueued_jobs { TicketOrderRefund.issue!(paid.reload, ticket_ids: [ paid.tickets.first.id ]) }
    expect(one.reload).to be_offered
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    travel_to(12.minutes.from_now + 30.seconds) do
      get manage_ticket_listing_waitlist_path(listing)
      expect(Nokogiri::HTML(response.body).at_css("[data-waitlist-state]").text).to include("Offered 1 seat at", "18 minutes left")
      expect(response.body).to include("1 seat held for them")
    end
    TicketPurchaseSettlement.settle!(one.offer_order.ticket_purchase, payment_intent_id: "pi_offer")
    get manage_ticket_listing_waitlist_path(listing)
    expect(response.body).to include("Purchased", "$25.00 from returned seats", "No longer in line")
  end

  # The switch sits with the orders boxes on Basic info since the settings were
  # tidied (2026-11-13); they save through the ticket page's action.
  it "is set for the Box office, and a production and a date can each override it" do
    setup.update!(waitlist_rules: nil)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    expect(WaitlistRules.for(listing)).to have_attributes(enabled: false, source: :box_office)

    get manage_ticketing_settings_section_path(section: "box_office")
    expect(response.body).to include("Take names for a waitlist when a date sells out", "Offer them in order", "Email everyone waiting", "I choose who gets them")
    patch manage_ticketing_settings_waitlist_path, params: { waitlist: { enabled: "1", way: "everyone", hold_minutes: "120" } }
    expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "box_office"))
    expect(WaitlistRules.for(TicketListing.find(listing.id))).to have_attributes(enabled: true, way: "everyone", hold_minutes: 120, source: :box_office)

    get manage_edit_production_ticketing_path(production, section: "dates")
    expect(response.body).to include("waitlist[own]", "Take names for a waitlist when a date sells out")
    patch manage_update_production_ticketing_path(production, section: "dates"), params: { waitlist: { own: "1", enabled: "1", way: "hand", hold_minutes: "1440" } }
    expect(response).to redirect_to(manage_edit_production_ticketing_path(production, section: "dates"))
    expect(WaitlistRules.for(TicketListing.find(listing.id))).to have_attributes(enabled: true, way: "hand", hold_minutes: 1440, source: :production)

    get manage_edit_ticket_listing_path(listing, section: "sales")
    expect(response.body).to include("waitlist[own]")
    patch manage_ticket_listing_path(listing), params: { section: "sales", waitlist: { own: "1", enabled: "0", way: "order", hold_minutes: "30" } }
    expect(WaitlistRules.for(TicketListing.find(listing.id))).to have_attributes(enabled: false, source: :listing)
    buy(2)
    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response.body).not_to include("Join the waitlist")
    get manage_ticket_listing_waitlist_path(listing)
    expect(response.body).to include("This date does not take names for a waitlist")

    patch manage_ticket_listing_path(listing), params: { section: "sales", waitlist: { own: "0" } }
    patch manage_update_production_ticketing_path(production, section: "dates"), params: { waitlist: { own: "0" } }
    expect(WaitlistRules.for(TicketListing.find(listing.id))).to have_attributes(enabled: true, way: "everyone", source: :box_office)
    get tickets_event_path(org: "starsandgarters", event: listing.slug)
    expect(response.body).to include("Join the waitlist", "we will email everyone on the waitlist, and the first to purchase has them")
  end

  it "emails everyone waiting at once when that is the way, once each time seats come back" do
    setup.update!(waitlist_rules: { "enabled" => true, "way" => "everyone" })
    paid = buy(2)
    pair = join("Pat Pair", "pat@example.com", 2)
    one = join("Solo Sam", "sam@example.com", 1)
    ActionMailer::Base.deliveries.clear

    perform_enqueued_jobs { TicketOrderRefund.issue!(paid.reload, ticket_ids: [ paid.tickets.first.id ]) }
    expect([ pair.reload.status, one.reload.status ]).to eq(%w[waiting waiting])
    back = ActionMailer::Base.deliveries.select { |m| m.subject.start_with?("Seats are back") }
    expect(back.flat_map(&:to)).to contain_exactly("pat@example.com", "sam@example.com")
    expect(back.first.body.encoded).to include(tickets_event_path(org: "starsandgarters", event: listing.slug), "whoever purchases them first")
    expect(listing.inventory.sold_out?).to be(false)

    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs { WaitlistOfferJob.perform_later }
    expect(ActionMailer::Base.deliveries.select { |m| m.subject.start_with?("Seats are back") }).to be_empty

    # Sam purchases the usual way and is off the line.
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "1" })
    order.update!(buyer_name: "Solo Sam", buyer_email: "Sam@example.com")
    TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_sam")
    expect(one.reload.status).to eq("bought")
    expect(pair.reload.status).to eq("waiting")
  end

  it "notifies the box office and waits for its choice when seats are offered by hand" do
    setup.update!(waitlist_rules: { "enabled" => true, "way" => "hand", "hold_minutes" => 1440 })
    paid = buy(2)
    first = join("First Up", "first-up@example.com", 1)
    second = join("Second Up", "second@example.com", 1)
    post handle_signin_path, params: { email_address: owner.email_address, password: password }
    get manage_path
    get manage_ticket_listing_waitlist_path(listing)
    expect(response.body).not_to include(manage_ticket_listing_waitlist_entry_offer_path(listing, first))

    expect {
      perform_enqueued_jobs { TicketOrderRefund.issue!(paid.reload, ticket_ids: [ paid.tickets.first.id ]) }
    }.to change { Notification.where(user: owner).count }.by_at_least(1)
    expect([ first.reload.status, second.reload.status ]).to eq(%w[waiting waiting])
    expect(listing.reload.waitlist_told_at).to be_present

    get manage_ticket_listing_waitlist_path(listing)
    expect(response.body).to include(manage_ticket_listing_waitlist_entry_offer_path(listing, first), "you choose who is offered them", "An offer is held for 24 hours.")
    post manage_ticket_listing_waitlist_entry_offer_path(listing, second)
    expect(flash[:notice]).to include("Offered 1 seat to Second Up; they have 24 hours.")
    expect(second.reload.status).to eq("offered")
    expect(second.offer_order.expires_at).to be_within(2.minutes).of(24.hours.from_now)
    expect(first.reload.status).to eq("waiting")

    post manage_ticket_listing_waitlist_entry_offer_path(listing, first)
    expect(flash[:alert]).to include("No seat is free for First Up's party of 1 right now.")
  end
end
