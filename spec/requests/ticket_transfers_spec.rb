# frozen_string_literal: true

require "rails_helper"

# Transferring tickets on the pages (1.7 plan §6): the buyer's order page,
# the page of whoever received a ticket, checkout's gift card, the three
# settings pages, a manager's order page, and working the door.
RSpec.describe "Transferring tickets", type: :request do
  include ActiveJob::TestHelper

  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true) } }
  let(:production) { create(:production, organization: org) }
  let(:show) { create(:show, production: production, date_and_time: 3.days.from_now) }
  let(:listing) { create(:ticket_listing, organization: org, show: show) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }

  before { TicketTransferTemplates.ensure! }

  def sign_in(user)
    create(:organization_role, :manager, user: user, organization: org) unless OrganizationRole.exists?(user: user, organization: org)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
    get manage_path
  end

  def sold_order(count = 2, on: listing, tier: general)
    order = TicketCheckout.start!(listing: on, quantities: { tier.id.to_s => count.to_s })
    order.update!(buyer_name: "Maya Ellis", buyer_email: "maya@example.com")
    TicketOrderSettlement.settle!(order)
    order.reload
  end

  def page = Nokogiri::HTML(response.body)

  describe "the buyer's order page" do
    it "has a Transfer this ticket button on each ticket, the window, and the line saying until when" do
      order = sold_order
      get tickets_order_path(token: order.token)

      expect(response.body.scan("Transfer this ticket").size).to be >= 2
      expect(page.at_css("[data-transfer-line]").text).to eq("Can't make it? You can transfer a ticket to someone else until #{(show.date_and_time - 2.hours).strftime('%-l:%M %p on %A, %B %-d')}.")
      modal = page.at_css("#transfer-ticket-#{order.tickets.order(:id).first.id}")
      expect(modal.text).to include("Their name", "Their email", "We'll email the ticket to this address.", "A note", "Transfer it",
                                    "Your copy of this ticket stops working, and you can't take it back.")
      expect(modal.at_css("form")["action"]).to eq(tickets_order_transfers_path(token: order.token))
    end

    it "has no button where the box office doesn't offer it, or after the cutoff" do
      order = sold_order
      profile.update!(transfers_enabled: false)
      get tickets_order_path(token: order.token)
      expect(response.body).not_to include("Transfer this ticket")

      profile.update!(transfers_enabled: true)
      travel_to(show.date_and_time - 1.hour) do
        get tickets_order_path(token: order.token)
        expect(response.body).not_to include("Transfer this ticket")
      end
    end

    it "transfers the ticket, says so, and shows it with no code" do
      order = sold_order
      ticket = order.tickets.order(:id).first
      old_code = ticket.code

      perform_enqueued_jobs do
        post tickets_order_transfers_path(token: order.token), params: { ticket_id: ticket.id, name: "Priya Raman", email: "priya@example.com", note: "See you there" }
      end
      expect(response).to redirect_to(tickets_order_path(token: order.token))
      follow_redirect!

      expect(response.body).to include("Priya Raman was emailed the ticket.")
      box = page.at_css("[data-transferred-ticket]")
      expect(box.text).to start_with("Transferred to Priya Raman on #{Time.current.strftime('%B %-d')}")
      expect(response.body).to include("The code you had for this ticket no longer works.")
      expect(response.body).not_to include(old_code, ticket.reload.code)
      expect(response.body.scan(">Transfer this ticket<").size + page.css("button").count { |b| b.text.strip == "Transfer this ticket" }).to be >= 1
      expect(page.at_css("#transfer-ticket-#{ticket.id}")).to be_nil
    end

    it "says why when it can't" do
      order = sold_order(1)
      post tickets_order_transfers_path(token: order.token), params: { ticket_id: order.tickets.first.id, name: "Priya Raman", email: "nope" }
      follow_redirect!
      expect(response.body).to include("Check their email address.")
      expect(order.tickets.first.reload).not_to be_transferred
    end
  end

  describe "the page of whoever received a ticket" do
    let(:order) { sold_order }
    let(:ticket) { order.tickets.order(:id).first }
    let!(:made) { TicketTransfers.transfer!(ticket, name: "Priya Raman", email: "priya@example.com", deliver: false) }

    it "isn't there until the ticket is emailed, then shows the code, the PDF, and the calendar, with nothing to transfer" do
      get tickets_transferred_path(token: made.token)
      expect(response).to have_http_status(:not_found)

      perform_enqueued_jobs { TicketTransfers.deliver!(made.token) }
      get tickets_transferred_path(token: made.token)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Your ticket", "Transferred by Maya Ellis", "so a refund is Maya Ellis's to request")
      expect(response.body).not_to include("Transfer this ticket", order.code + " ·", "$20")
      expect(page.css("svg").size).to be >= 1

      get tickets_transferred_pdf_path(token: made.token)
      expect(response.media_type).to eq("application/pdf")
      get tickets_transferred_calendar_path(token: made.token)
      expect(response.media_type).to eq("text/calendar")
    end

    it "says the first copy was transferred when its code is opened, and the new one opens the ticket" do
      get tickets_ticket_path(code: made.old_code)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("This ticket was transferred to Priya Raman on", "This code no longer works.")

      get tickets_ticket_path(code: made.new_code)
      expect(response.body).to include("Priya Raman")
      get tickets_ticket_path(code: "never-a-code")
      expect(response).to have_http_status(:not_found)
    end

    it "says so once the ticket went back to the buyer" do
      made.update_columns(sent_at: Time.current)
      TicketTransfers.take_back!(made, by: owner)
      get tickets_transferred_path(token: made.token)
      expect(response.body).to include("This ticket went back to Maya Ellis")
    end
  end

  describe "checkout" do
    it "offers Send these tickets as a gift, and not where transferring is disabled" do
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
      get tickets_checkout_path(token: order.token)
      card = page.at_css("[data-checkout-gift]")
      expect(card.text).to include("Send these tickets as a gift", "The tickets go to them. The receipt comes to you.", "Their name", "Their email",
                                   "We'll email their tickets to this address.", "A message", "Send them", "Right away", "On a day I choose", "Leave the price off their email")
      expect(card.css("input[type=checkbox]").map { |box| box["class"] }).to all(include("accent-pink-500"))

      expect(response.body).to include("email your receipt to this address.")

      profile.update!(transfers_enabled: false)
      get tickets_checkout_path(token: order.token)
      expect(page.at_css("[data-checkout-gift]")).to be_nil
      expect(response.body).not_to include("email your receipt to this address.")
    end

    it "keeps who the gift is for when they pay, and transfers the tickets once the order is paid" do
      free = listing.ticket_tiers.create!(name: "Community", price_cents: 0, quantity: 10)
      order = TicketCheckout.start!(listing: listing, quantities: { free.id.to_s => "2" })
      travel 5.seconds do
        post tickets_checkout_pay_path(token: order.token), as: :json,
             params: { buyer_name: "Maya Ellis", buyer_email: "maya@example.com", gift: { on: "1", name: "Priya Raman", email: "not-an-email" } }
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["error"]).to include("email address of the person")

        perform_enqueued_jobs do
          post tickets_checkout_pay_path(token: order.token), as: :json,
               params: { buyer_name: "Maya Ellis", buyer_email: "maya@example.com",
                         gift: { on: "1", name: "Priya Raman", email: "priya@example.com", message: "Happy birthday", when: "now", hide_price: "1" } }
        end
      end
      expect(order.reload).to have_attributes(status: "paid", gift_name: "Priya Raman", gift_email: "priya@example.com")
      expect(order.tickets.map(&:holder_email).uniq).to eq([ "priya@example.com" ])
      expect(ActionMailer::Base.deliveries.map(&:to)).to include([ "priya@example.com" ], [ "maya@example.com" ])

      get tickets_order_path(token: order.token)
      expect(response.body).to include("A gift to Priya Raman")
      order.tickets.each { |ticket| expect(response.body).not_to include(ticket.code) }
    end
  end

  describe "the settings" do
    before { sign_in(owner) }

    it "are a page of the box office's, after Work the door, and save" do
      get manage_ticketing_settings_section_path(section: "transfers")
      expect(response).to have_http_status(:ok)
      card = page.at_css("[data-settings-card='transfers']")
      expect(card.text).to include("Transferring tickets", "Can buyers transfer their own tickets?", "A ticket can be transferred until", "Can comps be transferred?",
                                   "Buyers see: Can't make it? You can transfer a ticket to someone else until 2 hours before the show.")
      expect(card.css("select option").map(&:text)).to eq([ "The show starts", "1 hour before the show", "2 hours before the show", "24 hours before the show" ])
      expect(card.at_css("select option[selected]").text).to eq("2 hours before the show")
      labels = Manage::TicketingSettingsController::SECTIONS.map { |key| Manage::TicketingSettingsController::SECTION_LABELS[key] }
      expect(labels[labels.index("Work the door") + 1]).to eq("Transferring tickets")

      patch manage_ticketing_settings_transfers_path, params: { ticketing_profile: { transfers_enabled: "0", transfer_cutoff_hours: "24", comp_transfers_enabled: "1" } }
      expect(response).to redirect_to(manage_ticketing_settings_section_path(section: "transfers"))
      expect(profile.reload).to have_attributes(transfers_enabled: false, transfer_cutoff_hours: 24, comp_transfers_enabled: true)
    end

    it "name the states where the button always shows" do
      show.location.update!(state: "CO")
      get manage_ticketing_settings_section_path(section: "transfers")
      expect(page.at_css("[data-transfer-states]").text).to include("Colorado", "the button is always shown")
    end

    it "let a production have its own, and a date its own again" do
      setup = ProductionTicketing.for(production).tap(&:save!)

      get manage_edit_production_ticketing_path(production, section: "transfers")
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Transferring tickets", "Can buyers transfer their own tickets?")
      patch manage_update_production_ticketing_path(production, section: "transfers"),
            params: { production_ticketing: { own_transfers: "1", transfers_enabled: "0", transfer_cutoff_hours: "1", comp_transfers_enabled: "0" } }
      expect(setup.reload).to have_attributes(transfers_enabled: false, transfer_cutoff_hours: 1)
      expect(TransferRules.for(TicketListing.find(listing.id))).to have_attributes(enabled: false, source: :production)

      get manage_edit_ticket_listing_path(listing, section: "transfers")
      expect(response).to have_http_status(:ok)
      patch manage_ticket_listing_path(listing, section: "transfers"),
            params: { ticket_listing: { own_transfers: "1", transfers_enabled: "1", transfer_cutoff_hours: "0", comp_transfers_enabled: "0" } }
      expect(TransferRules.for(TicketListing.find(listing.id))).to have_attributes(enabled: true, cutoff_hours: 0, source: :listing)

      patch manage_ticket_listing_path(listing, section: "transfers"), params: { ticket_listing: { own_transfers: "0" } }
      expect(TransferRules.for(TicketListing.find(listing.id)).source).to eq(:production)
      patch manage_update_production_ticketing_path(production, section: "transfers"), params: { production_ticketing: { own_transfers: "0" } }
      expect(TransferRules.for(TicketListing.find(listing.id)).source).to eq(:profile)
    end
  end

  describe "a manager's order page" do
    before { sign_in(owner) }

    it "transfers a ticket for the buyer whatever the switch says, and takes it back" do
      profile.update!(transfers_enabled: false)
      order = sold_order
      ticket = order.tickets.order(:id).first
      old_code = ticket.code

      get manage_ticket_order_path(order.id)
      card = page.at_css("[data-order-transfers]")
      expect(card.text).to include("Transferring tickets", "Held by Maya Ellis.")
      expect(page.at_css("#manage-transfer-#{ticket.id}")).to be_present

      post manage_ticket_order_transfers_path(order.id), params: { ticket_id: ticket.id, name: "Priya Raman", email: "priya@example.com" }
      expect(response).to redirect_to(manage_ticket_order_path(order.id))
      made = order.ticket_transfers.last
      expect(made).to have_attributes(to_name: "Priya Raman", transferred_by: owner)

      get manage_ticket_order_path(order.id)
      expect(page.at_css("[data-transfer-row='#{ticket.id}']").text).to include("Transferred to Priya Raman (priya@example.com)")
      expect(page.at_css("#take-back-#{made.id}").text).to include("Take this ticket back?", "Take it back")

      post manage_ticket_order_transfer_take_back_path(order.id, made.id)
      expect(response).to redirect_to(manage_ticket_order_path(order.id))
      expect(ticket.reload).to have_attributes(code: old_code, ticket_transfer_id: nil)
      get manage_ticket_order_path(order.id)
      expect(response.body).to include("Taken back from Priya Raman on")
    end
  end

  describe "working the door" do
    let(:show) { create(:show, production: production, date_and_time: 2.hours.from_now) }
    let(:order) { sold_order }
    let(:ticket) { order.tickets.order(:id).first }
    let!(:made) { TicketTransfers.transfer!(ticket, name: "Priya Raman", email: "priya@example.com", by: owner, deliver: false) }

    before { sign_in(owner) }

    it "says Not this copy for the code the ticket had, and admits nobody" do
      post door_check_in_path(listing), params: { code: made.old_code }, as: :json
      data = response.parsed_body
      expect(data["kind"]).to eq("transferred")
      expect(data["lines"]).to eq([ "Not this copy", "This ticket was transferred to Priya Raman on #{made.day_words}.",
                                    "Priya Raman has the ticket that works. General · #{order.code}" ])
      expect(data["scan"]).to eq("Maya Ellis · Transferred to Priya Raman")
      expect(ticket.reload.status).to eq("valid")
    end

    it "admits whoever holds the ticket, under their own name, with who transferred it" do
      post door_check_in_path(listing), params: { code: made.new_code }, as: :json
      data = response.parsed_body
      expect(data.values_at("kind", "holder", "message", "note")).to eq([ "admitted", "Priya Raman", "Admitted — General", "Transferred by Maya Ellis · #{order.code}" ])
      expect(data["party"]).to be_nil
    end

    it "lists them as a party of their own, found by their name, with the buyer's row saying where the ticket went" do
      get door_path(listing)
      rows = page.css("[data-door-target='list'] li[data-door-target='party']")
      expect(rows.size).to eq(2)
      buyer = rows.find { |row| row.text.include?("Maya Ellis") && !row.text.include?("Transferred by") }
      friend = rows.find { |row| row.text.include?("Transferred by Maya Ellis") }
      expect(buyer.text).to include("1 General", "1 ticket transferred to Priya Raman")
      expect(friend.text).to include("Priya Raman", order.code, "1 General")
      expect(friend["data-search"]).to include("priya raman", "priya@example.com", "maya ellis")

      get door_search_path(listing), params: { q: "Priya" }
      expect(response.body).to include("Transferred by Maya Ellis")
    end

    it "checks in one party of the order at a time" do
      post door_check_in_order_path(listing, order_id: order.id, holder: made.token), as: :json
      expect(response.parsed_body.values_at("kind", "holder")).to eq([ "admitted", "Priya Raman" ])
      expect(order.tickets.order(:id).map(&:status)).to eq(%w[checked_in valid])

      post door_check_in_order_path(listing, order_id: order.id, holder: "buyer"), as: :json
      expect(response.parsed_body.values_at("kind", "holder")).to eq([ "admitted", "Maya Ellis" ])

      get door_party_path(listing, order_id: order.id, holder: made.token)
      expect(response.body).to include("Transferred by Maya Ellis")
      expect(Nokogiri::HTML(response.body).css("li").size).to eq(1)
    end

    it "sends the phone a party for each holder and the copy that stopped working" do
      get door_guest_list_path(listing), as: :json
      data = response.parsed_body
      friend = data["orders"].find { |party| party["name"] == "Priya Raman" }
      buyer = data["orders"].find { |party| party["name"] == "Maya Ellis" }
      expect(friend).to include("id" => "#{order.id}-#{made.token}", "order_id" => order.id, "by" => "Maya Ellis", "notes" => [ "Transferred by Maya Ellis" ])
      expect(friend["tickets"].map { |t| t["code"] }).to eq([ made.new_code ])
      expect(buyer).to include("id" => order.id, "notes" => [ "1 ticket transferred to Priya Raman" ])
      gone = data["gone"].find { |row| row["code"] == made.old_code }
      expect(gone).to include("title" => "Not this copy", "scan" => "Maya Ellis · Transferred to Priya Raman")
    end

    it "keeps for a look a copy let in by a phone whose guest list was from before the transfer" do
      actions = TicketDoorActions.new(listing, owner, level: :manager, device_id: "phone-1", device_name: "iPhone")
      applied = actions.apply([ { id: "a1", kind: "check_in", at: Time.current.iso8601, ticket_id: ticket.id, code: made.old_code } ])
      expect(applied.first).to have_attributes(outcome: "checked_in", needs_look: true)
      expect(applied.first.note).to include("the copy it had before it was transferred", "transferred to Priya Raman")
    end
  end
end
