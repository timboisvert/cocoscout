# frozen_string_literal: true

require "rails_helper"

# Transferring tickets (1.7 plan §6): the ticket gets a new code and the
# one it had stops working; whoever received it is emailed it and becomes a
# patron, never a follower; the order and the money stay with the buyer.
RSpec.describe TicketTransfers do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let!(:profile) { TicketingProfile.for(org).tap { |p| p.update!(enabled: true) } }
  let(:show) { create(:show, production: create(:production, organization: org), date_and_time: 3.days.from_now) }
  let(:listing) { create(:ticket_listing, organization: org, show: show) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }
  let(:manager) { create(:user) }

  before { TicketTransferTemplates.ensure! }

  def sold_order(count = 2, name: "Maya Ellis", email: "maya@example.com")
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => count.to_s })
    order.update!(buyer_name: name, buyer_email: email)
    TicketOrderSettlement.settle!(order)
    order.reload
  end

  def transfer(ticket, **options)
    described_class.transfer!(ticket, name: "Priya Raman", email: "priya@example.com", **options)
  end

  describe "the settings" do
    it "are enabled by default, with two hours and no comps, and a date's own answers win over the production's and the box office's" do
      rules = TransferRules.for(listing)
      expect([ rules.enabled, rules.cutoff_hours, rules.comps, rules.source ]).to eq([ true, 2, false, :profile ])
      expect(rules.buyer_words).to eq("Can't make it? You can transfer a ticket to someone else until 2 hours before the show.")

      profile.update!(transfers_enabled: false)
      expect(TransferRules.for(listing).enabled).to be(false)
      listing.update!(TransferRules.attributes_from({ transfers_enabled: "1", transfer_cutoff_hours: "24", comp_transfers_enabled: "1" }))
      rules = TransferRules.for(TicketListing.find(listing.id))
      expect([ rules.enabled, rules.cutoff_hours, rules.comps, rules.source ]).to eq([ true, 24, true, :listing ])
      listing.update!(TransferRules.attributes_from({}, own: false))
      expect(TransferRules.for(TicketListing.find(listing.id)).source).to eq(:profile)
    end

    it "keep the button in Colorado and Virginia whatever the switch says" do
      profile.update!(transfers_enabled: false)
      order = sold_order(1)
      expect(described_class.offered(order)).to be_empty

      show.location.update!(state: "CO")
      expect(described_class.offered(order.reload).size).to eq(1)
      expect(TransferRules.open_states([ show.location ])[:always]).to eq([ "Colorado" ])
    end
  end

  describe "a buyer transferring a ticket" do
    it "gives the ticket a new code, keeps the old one for the scanner, and leaves the order and the money alone" do
      order = sold_order
      ticket = order.tickets.order(:id).first
      old_code = ticket.code
      total = order.total_cents

      made = perform_enqueued_jobs { transfer(ticket, note: "Enjoy the show") }

      ticket.reload
      expect(ticket.code).not_to eq(old_code)
      expect(ticket.code).to eq(made.new_code)
      expect([ ticket.holder_name, ticket.holder_email, ticket.status ]).to eq([ "Priya Raman", "priya@example.com", "valid" ])
      expect(ticket).to be_transferred
      expect(made).to have_attributes(old_code: old_code, from_name: "Maya Ellis", from_email: "maya@example.com", kind: "transfer", note: "Enjoy the show")
      expect(made.reload.sent_at).to be_present
      expect(Ticket.scanned(old_code, listing: listing)).to be_nil
      expect(described_class.trace(old_code)).to eq(made)
      expect(order.reload).to have_attributes(total_cents: total, buyer_email: "maya@example.com", status: "paid")
    end

    it "emails whoever received it their ticket, with the new code and never the old one" do
      order = sold_order
      ticket = order.tickets.order(:id).first
      old_code = ticket.code
      perform_enqueued_jobs { transfer(ticket) }

      mail = ActionMailer::Base.deliveries.find { |m| m.to == [ "priya@example.com" ] }
      expect(mail.subject).to include("Maya Ellis")
      html = mail.html_part.body.to_s
      expect(html).to include("Transferred by Maya Ellis", "/tickets/my-tickets/#{ticket.reload.transfer.token}")
      expect(html).not_to include(old_code)
      # The buyer's own copies never carry the ticket that left.
      buyer_html = TicketOrderMailer.confirmation(order.reload).html_part.body.to_s
      expect(buyer_html).not_to include(ticket.code)
      expect(TicketPdf.new(order).send(:tickets_for, order).map(&:id)).to eq([ order.tickets.order(:id).last.id ])
    end

    it "makes them a patron marked as having received a ticket, and never a follower" do
      order = sold_order
      expect { transfer(order.tickets.first) }.not_to change(MailingListMembership, :count)
      patron = Patrons.find(org, "priya@example.com")
      expect(patron).to have_attributes(name: "Priya Raman", origin: "received")
    end

    it "is refused after the cutoff, once checked in, for a ticket already transferred, and where the box office doesn't offer it" do
      order = sold_order(3)
      first, second, third = order.tickets.order(:id).to_a
      transfer(first)
      expect { transfer(first.reload) }.to raise_error(TicketTransfers::Error, /already transferred to Priya Raman/)

      TicketDoor.new(listing, manager).admit(second)
      expect { transfer(second.reload) }.to raise_error(TicketTransfers::Error, /checked in/)

      travel_to(show.date_and_time - 90.minutes) do
        expect { transfer(third) }.to raise_error(TicketTransfers::Error, /could be transferred until/)
        # A manager isn't held to the cutoff.
        expect(transfer(third, by: manager)).to be_persisted
      end

      profile.update!(transfers_enabled: false)
      other = sold_order(1, name: "Jordan Ellis", email: "jordan@example.com").tickets.first
      expect { transfer(other) }.to raise_error(TicketTransfers::Error, /doesn't offer transferring/)
    end

    it "keeps a comp with the person it was issued to unless comps can be transferred" do
      comp = TicketDoor.new(listing, manager).sell({ general.id.to_s => "1" }, kind: "comp", buyer_name: "Jordan Ellis", buyer_email: "jordan@example.com")
      Ticket.where(id: comp.tickets.select(:id)).update_all(status: "valid", checked_in_at: nil)
      ticket = comp.tickets.first.reload
      expect(described_class.offered(comp.reload)).to be_empty
      profile.update!(comp_transfers_enabled: true)
      expect(described_class.offered(comp.reload)).to eq([ ticket ])
    end

    it "retires the buyer's wallet pass and publishes ticket.transferred" do
      order = sold_order(1)
      ticket = order.tickets.first
      pass = WalletPasses.for(ticket)
      endpoint = WebhookEndpoint.create!(organization: org, url: "https://example.com/hooks", events: [ "ticket.transferred" ])

      old_code = ticket.code
      transfer(ticket)

      expect(pass.reload).to have_attributes(retired_code: old_code, retired_words: "This ticket was transferred to Priya Raman.")
      expect(pass.retired_at).to be_present
      expect(WalletPasses::Facts.new(ticket.reload, pass: pass).state).to eq(:inactive)
      expect(WalletPasses.for(ticket.reload)).not_to eq(pass)
      delivery = endpoint.webhook_deliveries.last
      expect(delivery.event).to eq("ticket.transferred")
      expect(delivery.payload.dig("data", "transferred_to", "name")).to eq("Priya Raman")
      expect(delivery.payload.dig("data", "ticket", "holder_email")).to eq("priya@example.com")
    end
  end

  describe "a manager taking a ticket back" do
    it "gives the ticket the code it had, stops the other person's code, and emails both" do
      order = sold_order
      ticket = order.tickets.order(:id).first
      old_code = ticket.code
      made = perform_enqueued_jobs { transfer(ticket) }
      friend_code = ticket.reload.code
      ActionMailer::Base.deliveries.clear

      perform_enqueued_jobs { described_class.take_back!(made, by: manager) }

      ticket.reload
      expect([ ticket.code, ticket.holder_name, ticket.holder_email ]).to eq([ old_code, nil, nil ])
      expect(ticket).not_to be_transferred
      expect(made.reload).to have_attributes(taken_back_by: manager)
      expect(described_class.trace(friend_code)).to eq(made)
      expect(described_class.scan_words(made)[:message]).to start_with("This ticket went back to Maya Ellis on")
      expect(ActionMailer::Base.deliveries.map(&:to)).to contain_exactly([ "priya@example.com" ], [ "maya@example.com" ])
      # It can be transferred again afterward.
      expect(transfer(ticket)).to be_persisted
    end

    it "is refused once the other person is checked in" do
      order = sold_order(1)
      made = transfer(order.tickets.first)
      TicketDoor.new(listing, manager).admit(order.tickets.first.reload)
      expect { described_class.take_back!(made, by: manager) }.to raise_error(TicketTransfers::Error, /checked in/)
    end
  end

  describe "tickets sent as a gift" do
    def gift_order(raw)
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2" })
      order.update!(buyer_name: "Maya Ellis", buyer_email: "maya@example.com")
      described_class.save_gift!(order, raw)
      perform_enqueued_jobs { TicketOrderSettlement.settle!(order) }
      order.reload
    end

    it "transfers every ticket at purchase to one page, emails them at once, and sends the buyer a receipt with no codes" do
      order = gift_order({ on: "1", name: "Priya Raman", email: "priya@example.com", message: "Happy birthday", hide_price: "1" })

      transfers = order.ticket_transfers.to_a
      expect(transfers.size).to eq(2)
      expect(transfers.map(&:token).uniq.size).to eq(1)
      expect(transfers).to all(have_attributes(kind: "gift", hide_price: true, note: "Happy birthday"))
      expect(order.tickets.map(&:holder_name).uniq).to eq([ "Priya Raman" ])

      to_friend = ActionMailer::Base.deliveries.select { |m| m.to == [ "priya@example.com" ] }
      expect(to_friend.size).to eq(1)
      html = to_friend.first.html_part.body.to_s
      expect(html).to include("A gift from Maya Ellis", "Happy birthday")
      expect(html).not_to include("$20.00")
      receipt = ActionMailer::Base.deliveries.find { |m| m.to == [ "maya@example.com" ] }
      body = receipt.html_part.body.to_s
      expect(body).to include("Priya Raman")
      order.tickets.each { |ticket| expect(body).not_to include(ticket.code) }
    end

    it "waits for the day the buyer chose, then the sweep sends them" do
      at = 1.day.from_now.change(usec: 0)
      order = gift_order({ on: "1", name: "Priya Raman", email: "priya@example.com", when: "later", at: at.strftime("%Y-%m-%dT%H:%M") })
      expect(order.ticket_transfers.pluck(:sent_at).compact).to be_empty
      expect(ActionMailer::Base.deliveries.map(&:to)).not_to include([ "priya@example.com" ])

      travel_to(at + 10.minutes) { perform_enqueued_jobs { TicketTransferNotices.sweep! } }
      expect(order.ticket_transfers.reload.pluck(:sent_at).compact.size).to eq(2)
      expect(ActionMailer::Base.deliveries.count { |m| m.to == [ "priya@example.com" ] }).to eq(1)
    end

    it "checks who the tickets are for, and isn't offered where transferring is disabled" do
      order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "1" })
      expect { described_class.save_gift!(order, { on: "1", name: "", email: "priya@example.com" }) }.to raise_error(TicketTransfers::Error, /name/)
      expect { described_class.save_gift!(order, { on: "1", name: "Priya Raman", email: "nope" }) }.to raise_error(TicketTransfers::Error, /email/)
      expect(described_class.gift_offered?(order)).to be(true)
      profile.update!(transfers_enabled: false)
      expect(described_class.gift_offered?(order.reload)).to be(false)
    end
  end

  describe "notices to whoever holds a transferred ticket" do
    let(:order) { sold_order }
    let(:ticket) { order.tickets.order(:id).first }
    let!(:made) { perform_enqueued_jobs { transfer(ticket) } }

    before { ActionMailer::Base.deliveries.clear }

    def to_friend = ActionMailer::Base.deliveries.select { |m| m.to == [ "priya@example.com" ] }

    it "says once when the date moves" do
      show.update_columns(date_and_time: show.date_and_time + 1.day)
      2.times { perform_enqueued_jobs { TicketTransferNotices.sweep! } }
      expect(to_friend.size).to eq(1)
      expect(to_friend.first.subject).to match(/new|moved|changed/i)
    end

    it "says once when the date is canceled, and once when the ticket is refunded" do
      show.update_columns(canceled: true)
      2.times { perform_enqueued_jobs { TicketTransferNotices.sweep! } }
      expect(to_friend.size).to eq(1)

      other = sold_order(1, name: "Jordan Ellis", email: "jordan@example.com")
      show.update_columns(canceled: false)
      perform_enqueued_jobs { described_class.transfer!(other.tickets.first, name: "Priya Raman", email: "priya@example.com") }
      ActionMailer::Base.deliveries.clear
      Ticket.where(id: other.tickets.select(:id)).update_all(status: "refunded")
      2.times { perform_enqueued_jobs { TicketTransferNotices.sweep! } }
      expect(to_friend.size).to eq(1)
    end

    it "sends the reminder the morning the buyers' go out" do
      profile.update!(reminder_days_before: 2)
      made.update_columns(sent_at: 2.days.ago)
      day = show.date_and_time.to_date - profile.reminder_days_before
      2.times { perform_enqueued_jobs { TicketTransferNotices.remind!(profile, day) } }
      expect(to_friend.size).to eq(1)
      expect(to_friend.first.html_part.body.to_s).to include("/tickets/my-tickets/#{made.token}")
    end
  end

  describe "a transferred ticket moved to another date" do
    it "stays with whoever holds it" do
      order = sold_order(1)
      made = transfer(order.tickets.first)
      other = create(:ticket_listing, organization: org, show: create(:show, production: show.production, date_and_time: 5.days.from_now))
      other.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20)
      TicketOrderExchange.exchange!(order.reload, target: other, by: manager, email_them: false)

      moved = made.reload.current_ticket
      expect(moved.ticket_listing_id).to eq(other.id)
      expect([ moved.holder_name, moved.holder_email ]).to eq([ "Priya Raman", "priya@example.com" ])
    end
  end
end
