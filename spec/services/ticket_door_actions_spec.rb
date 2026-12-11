# frozen_string_literal: true

require "rails_helper"

# What a phone did while working the door with no connection, applied once
# it is back (TicketDoorActions): each action once however often it is
# sent, in order by the phone's time, and nothing refused. What does not
# add up is applied as far as it can be and kept with a note for the date's
# list in Ticketing.
RSpec.describe TicketDoorActions do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro) }
  let(:production) { create(:production, organization: org) }
  let(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true) } }
  let(:bottle) { create(:ticket_product, organization: org, name: "Champagne bottle", price_cents: 4_500) }
  let!(:setup) do
    profile
    ProductionTicketing.for(production).tap { |s| s.production_ticketing_products.create!(ticket_product: bottle, position: 0) }
  end
  # Tonight's show, open for check-in (DoorTonight).
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: 2.hours.from_now)) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 10) }
  let(:sam) { create(:user) }
  let(:pat) { create(:user) }

  def sold_order(count = 2, name: "Dana Scully", products: nil)
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => count.to_s })
    TicketCheckout.set_items!(order, products) if products
    order.update!(buyer_name: name, buyer_email: "dana@example.com")
    TicketOrderSettlement.settle!(order)
    order.reload
  end

  def batch(user = sam, level: :box_office, device: "phone-a")
    described_class.new(listing, user, level: level, device_id: device, device_name: "iPhone browser")
  end

  def action(kind, at: 5.minutes.ago, id: SecureRandom.uuid, **fields)
    { "id" => id, "kind" => kind, "at" => at.iso8601(3) }.merge(fields.transform_keys(&:to_s))
  end

  it "checks a ticket in at the phone's time, and records who, when, and which phone" do
    ticket = sold_order(1).tickets.sole
    at = 20.minutes.ago.change(usec: 0)

    row = freeze_time { batch.apply([ action("check_in", at: at, ticket_id: ticket.id, id: "a-1") ]).sole }

    expect(ticket.reload).to have_attributes(status: "checked_in", checked_in_at: at, checked_in_by: sam)
    expect(row).to have_attributes(client_id: "a-1", kind: "check_in", outcome: "checked_in", needs_look: false, note: nil, user: sam,
                                   ticket: ticket, ticket_order: ticket.ticket_order, acted_at: at, device_id: "phone-a",
                                   device_name: "iPhone browser", organization: org)
    expect(row.received_at).to be > at
  end

  it "applies an action once however many times it is sent" do
    ticket = sold_order(1).tickets.sole
    sent = [ action("check_in", ticket_id: ticket.id, id: "once") ]

    first = batch.apply(sent).sole
    ticket.reload
    stamp = ticket.checked_in_at
    again = batch.apply(sent).sole
    # Another phone, even another person, sending the same id changes nothing.
    third = batch(pat, device: "phone-b").apply(sent).sole

    expect([ again, third ]).to all(eq(first))
    expect(listing.door_actions.count).to eq(1)
    expect(first).to have_attributes(outcome: "checked_in", needs_look: false)
    expect(ticket.reload).to have_attributes(checked_in_at: stamp, checked_in_by: sam)
  end

  it "applies a batch in order by the phone's time, whatever order it arrives in" do
    ticket = sold_order(1).tickets.sole
    sent = [ action("check_in", at: 2.minutes.ago, ticket_id: ticket.id, id: "third"),
             action("undo", at: 4.minutes.ago, ticket_id: ticket.id, id: "second"),
             action("check_in", at: 6.minutes.ago, ticket_id: ticket.id, id: "first") ]

    rows = batch.apply(sent)

    expect(rows.map(&:client_id)).to eq(%w[first second third])
    expect(rows.map(&:outcome)).to eq(%w[checked_in unchecked checked_in])
    expect(rows.map(&:needs_look)).to all(be(false))
    expect(ticket.reload.status).to eq("checked_in")
    expect(ticket.unchecks.count).to eq(1)
  end

  it "never checks anyone in ahead of now when the phone's clock runs fast" do
    ticket = sold_order(1).tickets.sole

    row = batch.apply([ action("check_in", at: 3.hours.from_now, ticket_id: ticket.id) ]).sole

    expect(row.acted_at).to be <= Time.current
    expect(ticket.reload.checked_in_at).to be <= Time.current
  end

  describe "what does not add up" do
    it "keeps a ticket checked in twice for someone to look at, and leaves the first check-in standing" do
      ticket = sold_order(1).tickets.sole
      TicketDoor.new(listing, pat).admit(ticket, at: 30.minutes.ago)

      row = batch.apply([ action("check_in", at: 10.minutes.ago, ticket_id: ticket.id) ]).sole

      expect(row).to have_attributes(outcome: "already", needs_look: true, ticket: ticket)
      expect(row.note).to include("Dana Scully's ticket", "was checked in twice", "with no connection")
      expect(row).to be_to_look_at
      expect(ticket.reload.checked_in_by).to eq(pat)
    end

    it "takes the same person checking the same ticket in twice within two minutes as one check-in" do
      ticket = sold_order(1).tickets.sole
      # The check-in went through, and its answer never reached the phone.
      TicketDoor.new(listing, sam).admit(ticket, at: 10.minutes.ago)

      row = batch.apply([ action("check_in", at: 10.minutes.ago + 20.seconds, ticket_id: ticket.id) ]).sole

      expect(row).to have_attributes(outcome: "already", needs_look: false, note: nil)
    end

    it "keeps a refunded ticket that was let in" do
      ticket = sold_order(1).tickets.sole
      ticket.update!(status: "refunded")

      row = batch.apply([ action("check_in", code: "https://cocoscout.com/tickets/v/#{ticket.code}") ]).sole

      expect(row).to have_attributes(outcome: "not_valid", needs_look: true, ticket: ticket, code: ticket.code)
      expect(row.note).to include("had been refunded", "was let in")
      expect(ticket.reload.status).to eq("refunded")
    end

    it "keeps a code that is no ticket" do
      row = batch.apply([ action("check_in", code: "NOT-A-TICKET") ]).sole

      expect(row).to have_attributes(outcome: "unknown", needs_look: true, ticket: nil, code: "NOT-A-TICKET")
      expect(row.note).to include("A code that is not a ticket (NOT-A-TICKET) was let in")
    end

    it "checks in a ticket purchased after the phone lost its connection, found by its code" do
      ticket = sold_order(1).tickets.sole

      row = batch.apply([ action("check_in", code: ticket.code) ]).sole

      expect(row).to have_attributes(outcome: "checked_in", needs_look: false, ticket: ticket)
      expect(ticket.reload.status).to eq("checked_in")
    end

    it "keeps a ticket for another date, and says nothing about another organization's ticket" do
      other_listing = create(:ticket_listing, organization: org, show: create(:show, production: production, date_and_time: 3.days.from_now))
      other_tier = other_listing.ticket_tiers.create!(name: "General", price_cents: 1_000)
      other = TicketCheckout.start!(listing: other_listing, quantities: { other_tier.id.to_s => "1" })
      TicketOrderSettlement.settle!(other)
      elsewhere = create(:ticket_listing)
      their_tier = elsewhere.ticket_tiers.create!(name: "Balcony", price_cents: 1_000)
      theirs = TicketCheckout.start!(listing: elsewhere, quantities: { their_tier.id.to_s => "1" })
      TicketOrderSettlement.settle!(theirs)

      ours, stranger = batch.apply([ action("check_in", at: 6.minutes.ago, code: other.tickets.sole.code),
                                     action("check_in", at: 5.minutes.ago, code: theirs.tickets.sole.code) ])

      expect(ours).to have_attributes(outcome: "wrong_date", needs_look: true, ticket: other.tickets.sole)
      expect(ours.note).to include(other_listing.display_title)
      expect(stranger).to have_attributes(outcome: "wrong_date", needs_look: true, ticket: nil, ticket_order: nil)
      expect(stranger.note).to include("another organization")
      expect(stranger.note).not_to include("Balcony")
      expect(other.tickets.sole.reload.status).to eq("valid")
      expect(theirs.tickets.sole.reload.status).to eq("valid")
    end

    it "records an uncheck with nothing to take back without asking anyone to look" do
      ticket = sold_order(1).tickets.sole

      row = batch.apply([ action("undo", ticket_id: ticket.id) ]).sole

      expect(row).to have_attributes(outcome: "nothing_to_undo", needs_look: false)
    end
  end

  describe "products delivered" do
    it "marks a product delivered at the phone's time, and keeps one marked delivered twice" do
      order = sold_order(2, products: { bottle.id.to_s => "1" })
      item = order.ticket_order_items.sole
      at = 15.minutes.ago.change(usec: 0)

      first = batch.apply([ action("deliver", at: at, item_id: item.id) ]).sole
      second = batch(pat, device: "phone-b").apply([ action("deliver", at: 5.minutes.ago, item_id: item.id) ]).sole

      expect(first).to have_attributes(outcome: "delivered", needs_look: false, ticket_order_item: item, ticket_order: order)
      expect(item.reload).to have_attributes(fulfilled_quantity: 1, fulfilled_at: at, fulfilled_by: sam)
      expect(second).to have_attributes(outcome: "already", needs_look: true)
      expect(second.note).to include("Champagne bottle", "marked delivered twice")
    end
  end

  describe "comps" do
    it "issues comps as a comp order, everyone checked in at the phone's time" do
      at = 12.minutes.ago.change(usec: 0)

      row = batch.apply([ action("comp", at: at, quantities: { general.id.to_s => 2 }, buyer_name: " Fox  Mulder ") ]).sole

      order = row.ticket_order
      expect(row).to have_attributes(outcome: "comped", needs_look: false)
      expect(row.details).to include("buyer_name" => "Fox Mulder", "tickets" => 2)
      expect(order).to have_attributes(channel: "comp", status: "paid", buyer_name: "Fox Mulder", total_cents: 0)
      expect(order.tickets.pluck(:status, :checked_in_at, :checked_in_by_id).uniq).to eq([ [ "checked_in", at, sam.id ] ])
    end

    it "issues the same comps once however many times they are sent" do
      sent = [ action("comp", quantities: { general.id.to_s => 2 }, id: "comp-1") ]

      batch.apply(sent)
      batch.apply(sent)

      expect(listing.ticket_orders.where(channel: "comp").count).to eq(1)
    end

    it "records comps past the comp limit all the same, with a note" do
      profile.update!(comps_limit: "fixed", comps_per_show: 1)
      expect(listing.comps_left).to eq(1)

      row = batch.apply([ action("comp", quantities: { general.id.to_s => 2 }, buyer_name: "Fox Mulder") ]).sole

      expect(row).to have_attributes(outcome: "over_comp_limit", needs_look: true)
      expect(row.note).to include("issued 2 comps for Fox Mulder with no connection", "this date had 1 left to issue")
      expect(row.ticket_order.tickets.where(status: "checked_in").count).to eq(2)
    end

    it "records comps past the seats left all the same, with a note" do
      general.update!(quantity: 1)

      row = batch.apply([ action("comp", quantities: { general.id.to_s => 3 }) ]).sole

      expect(row).to have_attributes(outcome: "over_capacity", needs_look: true)
      expect(row.note).to include("more than the seats that were left")
      expect(row.ticket_order.tickets.count).to eq(3)
    end

    it "records comps issued while comps are off for the date, with a note" do
      profile.update!(comps_enabled: false)

      row = batch.apply([ action("comp", quantities: { general.id.to_s => 1 }) ]).sole

      expect(row).to have_attributes(outcome: "over_comp_limit", needs_look: true)
      expect(row.note).to include("comps are off for this date")
      expect(row.ticket_order.tickets.count).to eq(1)
    end

    it "does not record comps from someone who is not box office, and says so" do
      row = batch(level: :check_in).apply([ action("comp", quantities: { general.id.to_s => 1 }) ]).sole

      expect(row).to have_attributes(outcome: "not_allowed", needs_look: true, ticket_order: nil)
      expect(listing.ticket_orders.count).to eq(0)
    end
  end

  describe "cash" do
    it "records a cash sale, everyone checked in and its products handed over at the phone's time" do
      ProductionTicketing.for(production).update!(products_at_door: true)
      at = 9.minutes.ago.change(usec: 0)

      row = batch.apply([ action("cash", at: at, quantities: { general.id.to_s => 2 }, products: { bottle.id.to_s => 1 }, buyer_name: "Fox Mulder") ]).sole

      order = row.ticket_order
      expect(row).to have_attributes(outcome: "sold", needs_look: false)
      expect(row.details).to include("buyer_name" => "Fox Mulder", "tickets" => 2, "products" => { bottle.id.to_s => 1 })
      expect(order).to have_attributes(channel: "door_cash", money_path: "cash", status: "paid", paid_at: at, buyer_name: "Fox Mulder")
      expect(order.tickets.pluck(:status, :checked_in_at, :checked_in_by_id).uniq).to eq([ [ "checked_in", at, sam.id ] ])
      expect(order.ticket_order_items.sole).to have_attributes(fulfilled_at: at, fulfilled_by_id: sam.id)
      expect(order.ticket_order_items.sole.fulfilled?).to be(true)
    end

    it "records the same sale once however many times it is sent" do
      sent = [ action("cash", quantities: { general.id.to_s => 1 }, id: "cash-1") ]

      batch.apply(sent)
      batch.apply(sent)

      expect(listing.ticket_orders.where(channel: "door_cash").count).to eq(1)
    end

    it "records a sale past the seats left all the same, with a note" do
      general.update!(quantity: 1)

      row = batch.apply([ action("cash", quantities: { general.id.to_s => 3 }) ]).sole

      expect(row).to have_attributes(outcome: "over_capacity", needs_look: true)
      expect(row.note).to include("recorded a cash sale of 3 tickets with no connection", "more than the seats that were left")
      expect(row.ticket_order.tickets.count).to eq(3)
    end

    it "does not record a sale from someone who is not box office, and says so" do
      row = batch(level: :check_in).apply([ action("cash", quantities: { general.id.to_s => 1 }) ]).sole

      expect(row).to have_attributes(outcome: "not_allowed", needs_look: true, ticket_order: nil)
      expect(listing.ticket_orders.count).to eq(0)
    end
  end

  describe "Scan to pay" do
    # The checkout the buyer's phone started from the pay link (DoorPay).
    def scanned(code = "K7Q4AB", paid: true)
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" }, channel: "door_card", at_door: true)
      order.update!(code: code)
      TicketOrderSettlement.settle!(order) if paid
      order.reload
    end

    it "matches a paid order by its code, and names who let them in" do
      order = scanned

      row = batch.apply([ action("card", code: "k7q4ab", quantities: { general.id.to_s => 2 }, buyer_name: "Fox Mulder") ]).sole

      expect(row).to have_attributes(outcome: "paid", needs_look: false, ticket_order: order, code: "K7Q4AB")
      expect(order.reload.issued_by).to eq(sam)
      expect(order.tickets.pluck(:status, :checked_in_by_id).uniq).to eq([ [ "checked_in", sam.id ] ])
    end

    it "keeps a buyer with no payment for someone to look at, until the payment comes" do
      order = scanned(paid: false)

      row = batch.apply([ action("card", code: "K7Q4AB") ]).sole

      expect(row).to have_attributes(outcome: "not_paid", needs_look: true, ticket_order: order)
      expect(row.note).to include("with code K7Q4AB who paid with Scan to pay", "CocoScout has no payment for it")

      TicketOrderSettlement.settle!(order)

      expect(row.reload).to have_attributes(outcome: "paid", needs_look: false, note: nil)
    end

    it "keeps a code no buyer ever opened" do
      row = batch.apply([ action("card", code: "ZZZZZ2") ]).sole

      expect(row).to have_attributes(outcome: "not_paid", needs_look: true, ticket_order: nil)
    end
  end

  it "leaves out an action with no id or a kind it does not know, and applies the rest" do
    ticket = sold_order(1).tickets.sole

    rows = batch.apply([ { "kind" => "check_in", "ticket_id" => ticket.id }, action("sell", ticket_id: ticket.id),
                         "nonsense", action("check_in", ticket_id: ticket.id, id: "good") ])

    expect(rows.map(&:client_id)).to eq([ "good" ])
    expect(ticket.reload.status).to eq("checked_in")
  end

  it "keeps an action it could not apply for someone to look at, and goes on with the rest" do
    one, two = sold_order(2).tickets.order(:id).to_a
    door = instance_double(TicketDoor)
    allow(TicketDoor).to receive(:new).and_return(door)
    allow(door).to receive(:admit) do |ticket, at:|
      raise "boom" if ticket == one

      ticket.update!(status: "checked_in", checked_in_at: at)
      TicketDoor::Result.new(kind: :admitted, ticket: ticket, message: "Admitted")
    end

    broken, fine = batch.apply([ action("check_in", at: 6.minutes.ago, ticket_id: one.id, id: "bad"),
                                 action("check_in", at: 5.minutes.ago, ticket_id: two.id, id: "ok") ])

    expect(broken).to have_attributes(client_id: "bad", outcome: "error", needs_look: true)
    expect(broken.note).to include("could not record it")
    expect(fine).to have_attributes(outcome: "checked_in", needs_look: false)
    expect(one.reload.status).to eq("valid")
  end
end
