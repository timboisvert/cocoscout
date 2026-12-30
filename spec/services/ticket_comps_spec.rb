# frozen_string_literal: true

require "rails_helper"

# Giving tickets away: real orders at $0 that take seats and email the
# guests their tickets, all or nothing.
RSpec.describe TicketComps do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro) }
  let(:listing) { create(:ticket_listing, organization: org) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 5) }
  let!(:vip) { listing.ticket_tiers.create!(name: "VIP", price_cents: 3_500) }
  let(:manager) { create(:user) }

  def read(text, **options)
    described_class.parse(text, listing: listing, default_tier: general, **options)
  end

  def rows(paste) = paste.guests.map { |g| [ g.name, g.email, g.tier.name, g.quantity ] }

  it "reads a pasted guest list, every way it's pasted" do
    paste = read(<<~LIST)
      Dana Scully, Dana@Example.com, 2
      Fox Mulder\tfox@example.com
      Walter Skinner, 3, VIP
      Monica Reyes <monica@example.com>
      John Doggett <john@example.com>, 2
      Rosa\tDelgado\trosa@example.com\t4
      tkwan@example.com
      "Kersh, Alvin",alvin@example.com

    LIST
    expect(rows(paste)).to eq([
      [ "Dana Scully", "dana@example.com", "General", 2 ],
      [ "Fox Mulder", "fox@example.com", "General", 1 ],
      [ "Walter Skinner", nil, "VIP", 3 ],
      [ "Monica Reyes", "monica@example.com", "General", 1 ],
      [ "John Doggett", "john@example.com", "General", 2 ],
      [ "Rosa Delgado", "rosa@example.com", "General", 4 ],
      [ "tkwan@example.com", "tkwan@example.com", "General", 1 ],
      [ "Kersh, Alvin", "alvin@example.com", "General", 1 ]
    ])
    expect(paste.problems).to be_empty
  end

  it "skips a CSV's header row, and only a first line that looks like one" do
    paste = read("Name,Email,Tickets\nDana Scully,dana@example.com,2\nName,name@example.com\n")
    expect(rows(paste)).to eq([ [ "Dana Scully", "dana@example.com", "General", 2 ], [ "Name", "name@example.com", "General", 1 ] ])

    expect(rows(read("First Name\tLast Name\tEmail Address\nDana\tScully\tdana@example.com"))).to eq([ [ "Dana Scully", "dana@example.com", "General", 1 ] ])
    expect(rows(read("Dana Scully, 2"))).to eq([ [ "Dana Scully", nil, "General", 2 ] ])
  end

  it "leaves out a repeated email and keeps the lines it can't read as problems" do
    paste = read(<<~LIST)
      Dana Scully, dana@example.com
      Dana again, DANA@example.com, 3
      Fox, fox@example
      Two, a@example.com, b@example.com
      Skinner, 0
      ,,,
    LIST
    expect(rows(paste)).to eq([ [ "Dana Scully", "dana@example.com", "General", 1 ] ])
    expect(paste.repeats.map { |r| [ r.line, r.reason ] }).to eq([ [ 2, "Same email as line 1, so left out." ] ])
    expect(paste.problems.map { |p| [ p.line, p.reason ] }).to eq([
      [ 3, "fox@example isn't an email address." ],
      [ 4, "More than one email on this line." ],
      [ 5, "0 isn't a number of tickets to issue." ]
    ])
  end

  it "needs an email on every line when they're all to be emailed" do
    paste = read("Dana Scully, dana@example.com\nWalter Skinner", email_them: true)
    expect(rows(paste)).to eq([ [ "Dana Scully", "dana@example.com", "General", 1 ] ])
    expect(paste.problems.map(&:reason)).to eq([ "No email to send Walter Skinner their tickets." ])
  end

  it "previews a list against the comps, seats and allowance left" do
    preview = described_class.preview(listing, "A, 2\nB, a@example.com", tier: general, email_them: false, allowance_left: 5)
    expect([ preview.ready?, preview.total, preview.seats.map { |s| [ s[:tier].name, s[:asked], s[:left] ] } ]).to eq([ true, 3, [ [ "General", 3, 5 ] ] ])

    short = described_class.preview(listing, "A, 4\nB, 2", tier: general, email_them: false, allowance_left: 5)
    expect(short.ready?).to be(false)
    expect(short.blockers).to eq([ "You can issue 5 more comps for this date, and this list is 6.", "General has 5 seats left, and this list needs 6." ])

    expect(described_class.preview(listing, "A", tier: nil, email_them: false).stopper).to eq("Pick a ticket type.")
    expect(described_class.preview(listing, "", tier: general, email_them: false).stopper).to eq("Paste at least one person, one per line.")
  end

  it "gives free tickets that take seats and arrive by email" do
    guests = read("Dana Scully, dana@example.com, 2\nWalter Skinner").guests

    orders = nil
    expect { orders = described_class.give!(listing, guests, by: manager, note: "Guest of the cast") }
      .to have_enqueued_job(TicketOrderConfirmationJob).exactly(:once)

    dana = orders.first
    expect(dana.attributes.slice("status", "channel", "money_path", "total_cents", "platform_fee_cents", "issued_by_id", "note"))
      .to eq("status" => "paid", "channel" => "comp", "money_path" => "none", "total_cents" => 0,
             "platform_fee_cents" => 0, "issued_by_id" => manager.id, "note" => "Guest of the cast")
    expect(dana.tickets.pluck(:status, :price_cents, :discount_cents)).to all(eq([ "valid", 2_000, 2_000 ]))
    expect(listing.inventory.remaining(tier: general)).to eq(2)
    expect(OrgCashEntry.count + JournalEntry.count).to eq(0)
  end

  it "gives all of them or none" do
    guests = read("A, 3\nB, 3").guests
    expect { described_class.give!(listing, guests, by: manager) }.to raise_error(described_class::Error, /\AGeneral has only \d+ seats? left\.\z/)
    expect(TicketOrder.count).to eq(0)
  end

  it "refuses rows it can't use, and a canceled show" do
    bad = [ described_class::Guest.new(name: "Dana", email: "dana@@example", tier: general, quantity: 1) ]
    expect { described_class.give!(listing, bad, by: manager) }.to raise_error(described_class::Error, /Check Dana/)
    expect { described_class.give!(listing, [], by: manager) }.to raise_error(described_class::Error, /at least one/)

    listing.update!(status: "canceled")
    ok = read("Dana").guests
    expect { described_class.give!(listing, ok, by: manager) }.to raise_error(described_class::Error, /canceled/)
  end

  # Tim, 2026-12-30: Change this comp. "There's one person who has a comp and
  # her comp is in general admission and what I want to do is raise that to
  # two and switch it to VIP ... in one move."
  describe "changing a comp" do
    let(:order) { described_class.give!(listing, [ described_class::Guest.new(name: "Dana Scully", email: "dana@example.com", tier: general, quantity: 1) ], by: manager).sole }

    def change(counts, **options)
      described_class.change!(order, by: manager, name: order.buyer_name, email: order.buyer_email, counts: counts.transform_keys { |tier| tier.id.to_s }, manager: true, **options)
    end

    it "turns 1 General into 2 VIP in one move: the first ticket keeps its code, and one email carries them all" do
      first = order.tickets.sole
      clear_enqueued_jobs
      changed = nil
      expect { changed = change({ general => 0, vip => 2 }, email_them: true) }.to have_enqueued_job(TicketOrderConfirmationJob).with(order.id).exactly(:once)

      held = order.reload.tickets.where(status: "valid").order(:id).to_a
      expect(held.map { |t| [ t.ticket_tier, t.price_cents - t.discount_cents ] }).to eq([ [ vip, 0 ], [ vip, 0 ] ])
      expect(held.first).to have_attributes(id: first.id, code: first.code, price_cents: 3_500)
      expect([ order.total_cents, order.status, order.tickets.count ]).to eq([ 0, "paid", 2 ])
      expect([ listing.inventory.sold(tier: general), listing.inventory.sold(tier: vip) ]).to eq([ 0, 2 ])
      expect(changed.freed).to eq(general => 1)
      expect(described_class.changed_words(changed)).to eq("Dana Scully's comp is now 2 × VIP. 1 General seat is back on sale. dana@example.com was emailed both tickets.")
    end

    it "adds seats to a full ticket type only on a manager's word, and they are the guest's at once" do
      described_class.give!(listing, [ described_class::Guest.new(name: "Fox Mulder", email: nil, tier: general, quantity: 4) ], by: manager)
      order
      expect(listing.inventory.remaining(tier: general)).to eq(0)

      expect { change({ general => 3 }) }.to raise_error(described_class::Error, /General has no seats left\. Switch on adding seats/)
      expect { described_class.change!(order, by: manager, name: "Dana Scully", email: "dana@example.com", counts: { general.id.to_s => 3 }, manager: false, add_seats: true) }
        .to raise_error(described_class::Error, /can't be changed any more/)
      expect([ general.reload.quantity, order.reload.tickets.count ]).to eq([ 5, 1 ])

      changed = change({ general => 3 }, add_seats: true)
      expect(changed.added).to eq(general => 2)
      expect([ general.reload.quantity, listing.inventory.remaining(tier: general), order.reload.comp_added_seats ]).to eq([ 7, 0, { general.id.to_s => 2 } ])

      # Given up again, the added seats go away and are never on sale.
      changed = change({ general => 1 })
      expect(changed.taken_back).to eq(general => 2)
      expect([ general.reload.quantity, listing.inventory.remaining(tier: general), order.reload.comp_added_seats, order.status ]).to eq([ 5, 0, {}, "partially_refunded" ])
    end

    it "lets one date hold more than its room, when it is the room that is full" do
      general.update!(quantity: nil)
      location = listing.show.location || create(:location, organization: org)
      room = location.location_spaces.create!(name: "Main Stage", capacity: 2)
      listing.show.update!(location: location, location_space: room)
      described_class.give!(listing, [ described_class::Guest.new(name: "Fox Mulder", email: nil, tier: vip, quantity: 1) ], by: manager)
      order

      expect(described_class.window(listing)).to have_attributes(room_holds: 2, room_left: 0)
      expect { change({ general => 2 }) }.to raise_error(described_class::Error, /The room is full\./)
      changed = change({ general => 2 }, add_seats: true)
      expect([ changed.room_added, listing.reload.extra_places, listing.inventory.capacity, listing.inventory.remaining ]).to eq([ 1, 1, 3, 0 ])
      expect(room.reload.capacity).to eq(2)

      # Removed: the place goes away with the comp, unless the manager keeps it.
      _, back = described_class.remove!(order, by: manager, manager: true)
      expect([ back, listing.reload.extra_places, listing.inventory.remaining ]).to eq([ {}, 0, 1 ])
    end

    it "holds to checked-in tickets, the date's comp limit, and at least one ticket" do
      change({ general => 2 })
      order.reload.tickets.first.update!(status: "checked_in", checked_in_at: Time.current)
      expect { change({ general => 0, vip => 2 }) }.to raise_error(described_class::Error, /1 of the General ticket is checked in, so General can't go below 1/)
      expect { change({ general => 0, vip => 0 }) }.to raise_error(described_class::Error, /needs at least one ticket/)

      TicketingProfile.for(org).update!(comps_limit: "fixed", comps_per_show: 3)
      expect { change({ general => 2, vip => 2 }) }.to raise_error(described_class::Error, /This date has 1 comp left to issue, and this adds 2/)
      # A change of type alone issues no more comps.
      expect { change({ general => 1, vip => 1 }) }.not_to raise_error
      expect(order.reload.tickets.where(status: Ticket::SOLD_STATUSES).map { |t| t.ticket_tier.name }.sort).to eq(%w[General VIP])
    end

    it "is only for comps, and a sale is left alone" do
      sale = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "1" })
      expect { described_class.change!(sale, by: manager, name: "A", email: nil, counts: { general.id.to_s => 2 }, manager: true) }
        .to raise_error(described_class::Error, /Only a comp can be changed here/)
    end

    it "takes away the seats added for a comp when it is removed, or keeps them on sale" do
      described_class.give!(listing, [ described_class::Guest.new(name: "Fox Mulder", email: nil, tier: general, quantity: 4) ], by: manager)
      change({ general => 2 }, add_seats: true)
      _, back = described_class.remove!(order, by: manager, manager: true, keep_added: true)
      expect([ back, general.reload.quantity, listing.inventory.remaining(tier: general) ]).to eq([ {}, 6, 2 ])
    end
  end
end
