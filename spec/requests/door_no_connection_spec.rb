# frozen_string_literal: true

require "rails_helper"

# Working the door with no connection. The page keeps a copy of the date's
# guest list on the phone (GET guest-list, all of it or what changed since
# a time), works from it when the connection drops, and sends what it did
# once it is back (POST actions; TicketDoorActions has its own examples).
# What did not add up is on the date's page in Ticketing. The page's script
# (door_controller.js) has no examples: there is no JavaScript test runner
# here, so these cover the requests it makes and the markup it reads.
RSpec.describe "Working the door with no connection", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: owner) }
  let(:production) { create(:production, organization: org, name: "Rising Stars") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true) } }
  let(:bottle) { create(:ticket_product, organization: org, name: "Champagne bottle", price_cents: 4_500) }
  let!(:setup) { ProductionTicketing.for(production).tap { |s| s.production_ticketing_products.create!(ticket_product: bottle, position: 0) } }
  # Tonight's show, open for check-in (DoorTonight).
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: 2.hours.from_now)) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }
  let(:door_person) { create(:user, password: password) }
  let(:app_agent) { "CocoScout/1.5 (20; nav 2) CocoMenu/bar CocoAuth/1 CocoDoorSound/1 Hotwire Native iOS; Turbo Native iOS" }

  def sign_in(user)
    post handle_signin_path, params: { email_address: user.email_address, password: password }
  end

  def sold_order(count = 2, name: "Dana Scully", email: "dana@example.com", products: nil)
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => count.to_s })
    TicketCheckout.set_items!(order, products) if products
    order.update!(buyer_name: name, buyer_email: email)
    TicketOrderSettlement.settle!(order)
    order.reload
  end

  def guest_list(**params)
    get door_guest_list_path(listing, **params)
    expect(response).to have_http_status(:ok)
    response.parsed_body
  end

  def send_actions(actions, device: "phone-a")
    post door_actions_path(listing), params: { device_id: device, actions: actions }, as: :json
    response.parsed_body
  end

  describe "the guest list" do
    it "gives a ticket the codes of the tickets it replaced, so the first email's code lets its holder in" do
      balcony = listing.ticket_tiers.create!(name: "Balcony", price_cents: 1_500)
      order = sold_order(1)
      old = order.tickets.sole
      now = TicketOrderExchange.exchange!(order, target: listing, chosen_tiers: { general.id => balcony.id }, email_them: false, outside_policy: true).to_order.tickets.sole
      sign_in(owner)

      list = guest_list
      expect(list["orders"].sole["tickets"].sole).to include("id" => now.id, "code" => now.code, "codes" => [ old.code ], "type" => "Balcony")
      expect(list["gone"]).to eq([])

      # A phone that saved the list before the change taps the old ticket.
      sent = send_actions([ { id: "a1", kind: "check_in", ticket_id: old.id, at: Time.current.iso8601 } ])
      expect(now.reload.status).to eq("checked_in"), sent.inspect
    end

    it "carries what the page needs to work with no connection" do
      order = sold_order(2, products: { bottle.id.to_s => "1" })
      in_ticket, out_ticket = order.tickets.order(:id).to_a
      out_ticket.update!(external_barcode: "EB-123", holder_name: "Fox Mulder")
      TicketDoor.new(listing, owner).admit(in_ticket)
      comp = TicketDoor.new(listing, owner).sell({ general.id.to_s => "1" }, kind: "comp", buyer_name: "Walter Skinner")
      refunded = sold_order(1, name: "Alex Krycek").tickets.sole
      refunded.ticket_order.update!(status: "refunded")
      refunded.update!(status: "refunded")
      sign_in(owner)

      list = guest_list

      expect(list).to include("full" => true, "removed_order_ids" => [])
      expect(list["as_of"]).to be_present
      expect(list["csrf_token"]).to be_present
      expect(list["listing"]).to include("id" => listing.id, "seated" => false)
      expect(Time.zone.iso8601(list["listing"]["opens_at"])).to be < Time.current
      expect(list["counts"]).to include("checked_in" => 2, "sold" => 2, "comped" => 1, "available" => 17)
      expect(list["comps"]).to eq("allowed" => true, "left" => nil)
      # Cash and Scan to pay with no connection: the date's key for the pay link (DoorPay).
      expect(list["selling"]).to include("allowed" => true, "pay_key" => DoorPay.key(listing))
      expect(list["selling"]["pay_url"]).to end_with(door_pay_path(listing))

      # Alphabetical by name, as the page lists them; the refunded order is not on it.
      expect(list["orders"].pluck("name")).to eq([ "Dana Scully", "Walter Skinner" ])
      dana = list["orders"].first
      expect(dana).to include("id" => order.id, "code" => order.code, "email" => "dana@example.com", "how" => nil)
      expect(dana["tickets"]).to contain_exactly(
        a_hash_including("id" => in_ticket.id, "code" => in_ticket.code, "type" => "General", "in" => true, "barcode" => nil),
        a_hash_including("id" => out_ticket.id, "code" => out_ticket.code, "barcode" => "EB-123", "holder" => "Fox Mulder", "in" => false, "in_at" => nil)
      )
      expect(dana["tickets"].find { |t| t["in"] }["in_at"]).to be_present
      item = order.ticket_order_items.sole
      expect(dana["items"]).to eq([ { "id" => item.id, "label" => "1 × Champagne bottle", "quantity" => 1, "delivered" => false,
                                      "fulfill_url" => door_fulfill_path(listing, item_id: item.id) } ])
      expect(list["orders"].last).to include("id" => comp.id, "how" => "Comp")
      # A ticket that is no longer good comes by its code, so a scan can say so.
      expect(list["gone"]).to eq([ { "code" => refunded.code, "barcode" => nil, "words" => "This ticket was refunded" } ])
    end

    it "gives only what changed since a time, and the orders that left the list" do
      early = sold_order(1, name: "Dana Scully")
      leaving = sold_order(1, name: "Alex Krycek")
      sign_in(owner)
      # The phone's first copy, a minute after the last sale.
      first = travel(1.minute) { guest_list }
      expect(first["orders"].pluck("id")).to contain_exactly(early.id, leaving.id)

      travel 2.minutes do
        expect(guest_list(since: first["as_of"])).to include("full" => false, "orders" => [], "removed_order_ids" => [])
      end

      travel 3.minutes do
        late = sold_order(1, name: "Monica Reyes")
        TicketDoor.new(listing, owner).admit(early.tickets.sole)
        leaving.tickets.sole.update!(status: "refunded")
        leaving.update!(status: "refunded")

        changed = guest_list(since: first["as_of"])

        expect(changed["full"]).to be(false)
        expect(changed["orders"].pluck("id")).to contain_exactly(early.id, late.id)
        expect(changed["orders"].find { |o| o["id"] == early.id }["tickets"].sole).to include("in" => true)
        expect(changed["removed_order_ids"]).to eq([ leaving.id ])
        expect(changed["gone"].pluck("code")).to eq([ leaving.tickets.sole.code ])
        expect(changed["counts"]).to include("checked_in" => 1, "sold" => 2)
        expect(Time.zone.iso8601(changed["as_of"])).to be > Time.zone.iso8601(first["as_of"])
      end
    end

    it "takes a time it can't read as no time at all" do
      sold_order(1)
      sign_in(owner)

      expect(guest_list(since: "yesterday-ish")).to include("full" => true)
    end

    it "says comps and selling need a connection for someone who only checks in, and gives them no pay key" do
      org.ticketing_access_grants.create!(user: door_person, access_level: "check_in")
      sign_in(door_person)

      list = guest_list
      expect(list["comps"]).to include("allowed" => false)
      expect(list["selling"]).to eq("allowed" => false)
    end

    it "answers 401 when signed out, and not found without access to the date" do
      get door_guest_list_path(listing)
      expect(response).to have_http_status(:unauthorized)

      sign_in(door_person)
      get door_guest_list_path(listing)
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "sending what the phone did" do
    it "applies each action once, tells the phone what each came to, and gives the counts" do
      one, two = sold_order(2).tickets.order(:id).to_a
      org.ticketing_access_grants.create!(user: door_person, access_level: "check_in")
      sign_in(door_person)
      actions = [ { id: "a-2", kind: "check_in", ticket_id: two.id, at: 4.minutes.ago.iso8601 },
                  { id: "a-1", kind: "check_in", ticket_id: one.id, at: 6.minutes.ago.iso8601 },
                  { id: "a-3", kind: "check_in", code: "NOT-A-TICKET", at: 2.minutes.ago.iso8601 } ]

      answer = send_actions(actions)

      expect(response).to have_http_status(:ok)
      expect(answer["results"].pluck("id", "outcome", "needs_look")).to eq([ [ "a-1", "checked_in", false ], [ "a-2", "checked_in", false ], [ "a-3", "unknown", true ] ])
      expect(answer["results"].last["note"]).to include("A code that is not a ticket")
      expect(answer).to include("to_look_at" => 1, "more" => false)
      expect(answer["counts"]).to include("checked_in" => 2)
      expect(listing.door_actions.pluck(:device_id, :device_name).uniq).to eq([ [ "phone-a", "Computer browser" ] ])
      expect(listing.door_actions.pluck(:user_id).uniq).to eq([ door_person.id ])

      again = send_actions(actions)

      expect(again["results"].pluck("id", "outcome")).to eq(answer["results"].pluck("id", "outcome"))
      expect(listing.door_actions.count).to eq(3)
      expect(one.reload.checked_in_by).to eq(door_person)
    end

    it "answers an action it can't read, so the phone lets it go" do
      sign_in(owner)

      answer = send_actions([ { id: "odd", kind: "sell", at: Time.current.iso8601 } ])

      expect(answer["results"]).to eq([ { "id" => "odd", "outcome" => "ignored", "needs_look" => false, "note" => nil } ])
      expect(listing.door_actions.count).to eq(0)
    end

    it "takes them before the date opens for check-in, since the people are in" do
      later = create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: 5.days.from_now))
      tier = later.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20)
      order = TicketCheckout.start!(listing: later, quantities: { tier.id.to_s => "1" })
      TicketOrderSettlement.settle!(order)
      sign_in(owner)

      post door_actions_path(later), params: { actions: [ { id: "early", kind: "check_in", ticket_id: order.tickets.sole.id, at: Time.current.iso8601 } ] }, as: :json

      expect(response.parsed_body["results"].sole).to include("outcome" => "checked_in")
    end

    it "answers 401 when signed out, so the phone keeps its list, and not found without access" do
      ticket = sold_order(1).tickets.sole
      actions = [ { id: "a-1", kind: "check_in", ticket_id: ticket.id, at: Time.current.iso8601 } ]

      post door_actions_path(listing), params: { actions: actions }, as: :json
      expect(response).to have_http_status(:unauthorized)

      sign_in(door_person)
      post door_actions_path(listing), params: { actions: actions }, as: :json
      expect(response).to have_http_status(:not_found)
      expect(ticket.reload.status).to eq("valid")
    end
  end

  describe "the page" do
    def page(headers = {})
      get door_path(listing), headers: headers
      expect(response).to have_http_status(:ok)
      Nokogiri::HTML(response.body)
    end

    it "is told where the guest list and the actions go, and carries the bar, the notes, and what it draws from its copy" do
      setup.update!(products_at_door: true)
      order = sold_order(2, products: { bottle.id.to_s => "1" })
      sign_in(owner)

      doc = page
      root = doc.at_css("[data-controller~='door']")

      expect(root["data-door-saved-value"]).to eq("true")
      expect(root["data-door-guest-list-url-value"]).to eq(door_guest_list_path(listing))
      expect(root["data-door-actions-url-value"]).to eq(door_actions_path(listing))
      expect(root["data-action"]).to include("door-scanner:let-in->door#nativeLetIn")

      # The Offline pill is in the header's top left, hidden until the
      # script shows it; a tap opens the modal that says the rest (Tim,
      # 2026-12-11: the box was "enormous").
      pill = doc.at_css("header #door-connection-pill")
      expect(pill["class"]).to include("hidden")
      expect(pill.at_css("#door-connection-label").text).to eq("Offline")
      modal = doc.at_css("[data-door-target='connectionModal']")
      expect(modal["class"]).to include("hidden")
      expect(modal.at_css("[data-door-target='connectionTitle']").text).to eq("Working with no connection")
      expect(modal.at_css("[data-door-target='waitingWords']")).to be_present
      expect(modal.at_css("[data-door-target='connectionWords']")).to be_present

      # The apps' button for their saved copy of this page names the show.
      expect(root["data-saved-door-title"]).to eq(listing.display_title)

      # Sell's note with no connection: the script words it from what the
      # saved copy allows (door#offlineSellWords), with the buttons' names.
      sell = doc.at_css("form[data-door-target='sellPanel']")
      expect(sell["data-action"]).to eq("submit->door#sellSubmit")
      note = sell.at_css("[data-door-target='needsConnection']")
      expect(note["class"]).to include("hidden")
      expect(note["data-card-label"]).to eq("Card or phone pay")
      expect(note.at_css("[data-door-target='needsConnectionWords']")).to be_present
      expect(sell.at_css("[data-door-sell-target='row'][data-product='1']")["data-product-name"]).to eq("Champagne bottle")

      # Scan to pay with no connection: the code faces the buyer, and They paid lets them in.
      pay = doc.at_css("[data-door-target='payModal']")
      expect(pay["class"]).to include("hidden")
      %w[payLines payTotal payQr payCode].each { |name| expect(pay.at_css("[data-door-target='#{name}']")).to be_present, name }
      expect(pay.css("[data-action]").map { |el| el["data-action"] }).to include("door#payConfirmed", "door#payCanceled")
      expect(sell.at_css("[data-door-sell-target='row']")["data-tier-name"]).to eq("General")

      # What the script draws a party, a product, a sheet, and a ticket from.
      %w[savedPartyTemplate savedItemTemplate savedSheetTemplate savedTicketTemplate].each do |name|
        expect(doc.at_css("template[data-door-target='#{name}']")).to be_present, name
      end
      party = Nokogiri::HTML.fragment(doc.at_css("template[data-door-target='savedPartyTemplate']").inner_html)
      expect(party.at_css("li[data-door-target='party'][data-state][data-search][data-deliver]")).to be_present
      expect(party.css("[data-action]").map { |el| el["data-action"] }.uniq)
        .to contain_exactly("click->door#savedCheckInOne", "click->door#savedOpenParty", "click->door#savedCheckInAll")
      %w[tap first some done barsBox bars nameLine name code line accessBox access all items].each do |piece|
        expect(party.at_css("[data-saved='#{piece}']")).to be_present, piece
      end
      sheet = Nokogiri::HTML.fragment(doc.at_css("template[data-door-target='savedSheetTemplate']").inner_html)
      expect(sheet.css("[data-action]").map { |el| el["data-action"] }).to contain_exactly("click->door#savedSheetAllIn", "click->door#savedSheetAllOut")
      ticket = Nokogiri::HTML.fragment(doc.at_css("template[data-door-target='savedTicketTemplate']").inner_html)
      expect(ticket.css("[data-action]").map { |el| el["data-action"] }).to contain_exactly("click->door#savedTicketOut", "click->door#savedTicketIn")
      item = Nokogiri::HTML.fragment(doc.at_css("template[data-door-target='savedItemTemplate']").inner_html)
      expect(item.at_css("[data-action='click->door#savedDeliverTap']")).to be_present
      expect(doc.at_css("[data-door-target='savedWords']")).to be_present

      # The server's own rows say which order and product each tap is for,
      # so a tap that can't get through is done from the saved copy.
      row = doc.at_css("li[data-door-target='party']")
      tap = row.at_css("[data-action='click->door#checkInOrder']")
      expect([ tap["data-order-id"], tap["data-one"] ]).to eq([ order.id.to_s, "1" ])
      expect(row.at_css("[data-action='click->door#openParty']")["data-order-id"]).to eq(order.id.to_s)
      expect(row.at_css("[data-action='click->door#fulfill']")["data-item-id"]).to eq(order.ticket_order_items.sole.id.to_s)

      get door_party_path(listing, order_id: order.id)
      taps = Nokogiri::HTML.fragment(response.body).css("[data-action='click->door#partyChange']")
      expect(taps.map { |tap| tap["data-change"] }.uniq).to eq([ "in" ])
      expect(taps.map { |tap| tap["data-order-id"] }.uniq).to eq([ order.id.to_s ])
      expect(taps.filter_map { |tap| tap["data-ticket-id"] }).to match_array(order.tickets.pluck(:id).map(&:to_s))
    end

    it "stays as it was in an app install that does not keep the page, and changes in one that does" do
      sold_order(1)
      sign_in(owner)

      old = page("User-Agent" => app_agent)
      expect(old.at_css("[data-controller~='door']")["data-door-saved-value"]).to be_nil
      expect(old.at_css("[data-controller~='door']")["data-door-guest-list-url-value"]).to be_nil
      expect(old.at_css("[data-door-target='connectionModal']")).to be_nil
      expect(old.at_css("#door-connection-pill")).to be_nil
      expect(old.at_css("[data-door-target='needsConnection']")).to be_nil
      expect(old.at_css("template")).to be_nil
      expect(old.at_css("form[data-door-target='sellPanel']")["data-action"]).to be_nil
      # Its list and its taps are the ones it always had.
      expect(old.at_css("li[data-door-target='party'] [data-action='click->door#checkInOrder']")).to be_present

      kept = page("User-Agent" => app_agent.sub("CocoDoorSound/1", "CocoDoorSound/1 CocoDoorSaved/1"))
      expect(kept.at_css("[data-controller~='door']")["data-door-saved-value"]).to eq("true")
      expect(kept.at_css("[data-door-target='connectionModal']")).to be_present
      expect(kept.at_css("#door-connection-pill")).to be_present
    end

    it "does not offer comps with no connection to someone who only checks in" do
      org.ticketing_access_grants.create!(user: door_person, access_level: "check_in")
      sign_in(door_person)

      doc = page

      expect(doc.at_css("[data-door-target='connectionModal']")).to be_present
      expect(doc.at_css("[data-door-target='needsConnection']")).to be_nil
      expect(doc.at_css("form[data-door-target='sellPanel']")).to be_nil
      expect(doc.at_css("[data-door-target='payModal']")).to be_nil
    end
  end

  describe "the date's page in Ticketing" do
    before { create(:organization_role, :manager, user: owner, organization: org) }

    def manager_sign_in
      sign_in(owner)
      get manage_path
    end

    it "lists what did not add up until someone marks it looked at, and everything phones sent" do
      ticket = sold_order(1).tickets.sole
      TicketDoor.new(listing, door_person).admit(ticket, at: 30.minutes.ago)
      rows = TicketDoorActions.new(listing, owner, level: :manager, device_id: "abcd-1234", device_name: "iPhone app 1.5")
                              .apply([ { "id" => "x-1", "kind" => "check_in", "ticket_id" => ticket.id, "at" => 10.minutes.ago.iso8601 },
                                       { "id" => "x-2", "kind" => "comp", "quantities" => { general.id.to_s => 2 }, "buyer_name" => "Fox Mulder", "at" => 8.minutes.ago.iso8601 } ])
      manager_sign_in

      get manage_ticket_listing_path(listing)
      expect(response.body).to include(manage_ticket_listing_door_actions_path(listing))

      get manage_ticket_listing_door_actions_path(listing)
      expect(response).to have_http_status(:ok)
      doc = Nokogiri::HTML(response.body)
      look = doc.at_css("[data-door-actions='to-look-at']")
      expect(look.text.squish).to include("Dana Scully's ticket", "was checked in twice", "iPhone app 1.5 · 1234")
      expect(look.text.squish).not_to include("Fox Mulder")
      sent = doc.at_css("[data-door-actions='sent']").text.squish
      expect(sent).to include("Comps issued", "2 comps · Fox Mulder", "Issued and checked in", "Check-in", "Already done")

      post manage_ticket_listing_door_action_looked_at_path(listing, action_id: rows.first.id)
      expect(response).to redirect_to(manage_ticket_listing_door_actions_path(listing))
      expect(rows.first.reload).to have_attributes(looked_by: owner)
      expect(rows.first.looked_at).to be_present

      get manage_ticket_listing_door_actions_path(listing)
      doc = Nokogiri::HTML(response.body)
      expect(doc.at_css("[data-door-actions='to-look-at']").text.squish).to include("added up, or has been looked at")
      expect(doc.at_css("[data-door-actions='looked-at']").text.squish).to include("was checked in twice", "Looked at")
    end

    it "marks everything looked at in one go, and has no link from a date no phone has sent anything for" do
      manager_sign_in
      get manage_ticket_listing_path(listing)
      expect(response.body).not_to include(manage_ticket_listing_door_actions_path(listing))

      TicketDoorActions.new(listing, owner, level: :manager).apply([ { "id" => "u-1", "kind" => "check_in", "code" => "NOPE-1", "at" => 3.minutes.ago.iso8601 },
                                                                     { "id" => "u-2", "kind" => "check_in", "code" => "NOPE-2", "at" => 2.minutes.ago.iso8601 } ])
      get manage_ticket_listing_door_actions_path(listing)
      expect(Nokogiri::HTML(response.body).at_css("[data-door-actions='to-look-at']").text).to include("Mark all as looked at")

      post manage_ticket_listing_door_actions_looked_at_path(listing)
      expect(listing.door_actions.to_look_at.count).to eq(0)
      expect(listing.door_actions.where.not(looked_at: nil).count).to eq(2)
    end

    it "is not another organization's to open" do
      other = create(:ticket_listing)
      manager_sign_in

      get manage_ticket_listing_door_actions_path(other)
      expect(response).to have_http_status(:not_found)
    end
  end
end
