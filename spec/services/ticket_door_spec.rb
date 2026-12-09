# frozen_string_literal: true

require "rails_helper"

# The door on show night: scans, the wrong-ticket cases, whole parties,
# unchecking a mistake, and cash sales and comps at the door.
RSpec.describe TicketDoor do
  let(:org) { create(:organization, :pro) }
  # Tonight's show, its door open (DoorTonight): the door before it opens
  # has its own examples.
  let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: create(:production, organization: org), date_and_time: 2.hours.from_now)) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 10) }
  let(:door_person) { create(:user) }
  let(:door) { described_class.new(listing, door_person) }

  def sold_order(count = 2)
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => count.to_s })
    TicketOrderSettlement.settle!(order)
    order.reload
  end

  describe "#check_in" do
    it "admits a ticket from its QR link, its bare code, or another site's barcode" do
      order = sold_order(3)
      first, second, third = order.tickets.order(:id).to_a
      third.update!(external_barcode: "EB-123")

      expect(door.check_in("https://cocoscout.com/tickets/v/#{first.code}").kind).to eq(:admitted)
      expect(door.check_in(" #{second.code} ").kind).to eq(:admitted)
      expect(door.check_in("EB-123").kind).to eq(:admitted)
      expect(order.tickets.reload.pluck(:status).uniq).to eq([ "checked_in" ])
      expect(first.reload.checked_in_by).to eq(door_person)
    end

    it "says when a ticket was already used" do
      ticket = sold_order(1).tickets.sole
      door.check_in(ticket.code)
      result = door.check_in(ticket.code)
      expect(result.kind).to eq(:already)
      expect(result.message).to start_with("Already checked in at")
    end

    it "turns away a ticket for another show, a refunded ticket, and a made-up code" do
      other_listing = create(:ticket_listing, organization: org)
      other_tier = other_listing.ticket_tiers.create!(name: "General", price_cents: 1_000)
      other = TicketCheckout.start!(listing: other_listing, quantities: { other_tier.id.to_s => "1" })
      TicketOrderSettlement.settle!(other)
      refunded = sold_order(1).tickets.sole
      refunded.update!(status: "refunded")

      expect(door.check_in(other.tickets.sole.code).kind).to eq(:wrong_show)
      expect(door.check_in(refunded.code).kind).to eq(:not_valid)
      expect(door.check_in("nope").kind).to eq(:not_found)
      expect(door.check_in("").kind).to eq(:not_found)
      expect(other.tickets.sole.reload.status).to eq("valid")
    end

    it "says nothing about another theater's ticket" do
      other_org = create(:organization, :pro)
      other_listing = create(:ticket_listing, organization: other_org)
      other_tier = other_listing.ticket_tiers.create!(name: "General", price_cents: 1_000)
      other = TicketCheckout.start!(listing: other_listing, quantities: { other_tier.id.to_s => "1" })
      TicketOrderSettlement.settle!(other)

      result = door.check_in(other.tickets.sole.code)
      expect(result.kind).to eq(:wrong_show)
      expect(result.ticket).to be_nil
      expect(result.message).to eq("This ticket isn't for this organization")
      expect(other.tickets.sole.reload.status).to eq("valid")
    end

    it "never admits one ticket twice, even from two phones at once" do
      ticket = sold_order(1).tickets.sole
      phone_a = described_class.new(listing, door_person)
      phone_b = described_class.new(listing, create(:user))
      kinds = [ phone_a.admit(Ticket.find(ticket.id)), phone_b.admit(Ticket.find(ticket.id)) ].map(&:kind)
      expect(kinds).to contain_exactly(:admitted, :already)
    end
  end

  it "checks in a whole party, skipping anyone already in" do
    order = sold_order(4)
    door.check_in(order.tickets.first.code)
    results = door.check_in_order(order)
    expect(results.map(&:kind)).to eq(%i[admitted admitted admitted])
    expect(door.counts).to eq(checked_in: 4, sold: 4, comped: 0, available: 6, left: { general.id => 6 })
  end

  it "checks in one of a party per tap, the dearest ticket first" do
    vip = listing.ticket_tiers.create!(name: "VIP", price_cents: 5_000, quantity: 10)
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "1", vip.id.to_s => "1" })
    TicketOrderSettlement.settle!(order)
    first = door.check_in_next(order.reload)
    expect([ first.kind, first.ticket.ticket_tier ]).to eq([ :admitted, vip ])
    expect(door.check_in_next(order).ticket.ticket_tier).to eq(general)
    expect(door.check_in_next(order)).to be_nil
  end

  describe "#uncheck" do
    # Tim, 2026-11-16: a mistake is often found later, by someone else.
    it "lets anyone at tonight's door take back any check-in, at any time, and keeps a record" do
      order = sold_order(2)
      first, second = order.tickets.order(:id).to_a
      door.check_in_order(order)
      other = create(:user)

      travel 30.minutes do
        expect(described_class.new(listing, other).uncheck([ first.reload ])).to eq([ first ])
      end
      expect([ first.reload.status, first.checked_in_at, first.checked_in_by_id ]).to eq([ "valid", nil, nil ])
      expect(second.reload.status).to eq("checked_in")
      record = first.unchecks.sole
      expect([ record.unchecked_by, record.checked_in_by, record.ticket_listing ]).to eq([ other, door_person, listing ])
      expect(record.checked_in_at).to be_present

      # Its code scans again.
      expect(door.check_in(first.code).kind).to eq(:admitted)
    end

    it "skips a ticket that isn't in, and one for another show" do
      ticket = sold_order(1).tickets.sole
      elsewhere = create(:ticket_listing, organization: org)
      expect(door.uncheck([ ticket ])).to eq([])
      door.check_in(ticket.code)
      expect(described_class.new(elsewhere, door_person).uncheck([ ticket.reload ])).to eq([])
      expect(TicketUncheck.count).to eq(0)
    end
  end

  describe "#sell" do
    it "records cash at the door: no fees, checked in, on the show's financials and in the books as door cash" do
      TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
      order = door.sell({ general.id.to_s => "2" }, kind: "cash", buyer_name: "  Walk  Up ")

      expect([ order.channel, order.money_path, order.status, order.buyer_name ]).to eq([ "door_cash", "cash", "paid", "Walk Up" ])
      expect([ order.platform_fee_cents, order.processing_cents, order.tax_cents, order.total_cents ]).to eq([ 0, 0, 410, 4_410 ])
      expect(order.tickets.pluck(:status).uniq).to eq([ "checked_in" ])
      expect(OrgCashEntry.where(source: order)).to be_empty

      expect(ChartOfAccounts.account(org, :door_cash).natural_balance_cents).to eq(4_410)
      expect(ChartOfAccounts.account(org, :ticket_income).natural_balance_cents).to eq(4_000)
      expect(ChartOfAccounts.account(org, :tax_to_remit).natural_balance_cents).to eq(410)
      expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)

      line = listing.show.reload.show_financials.ticket_sales_lines.sole
      expect([ line.tickets_sold, line.amount.to_f ]).to eq([ 2, 40.0 ])
    end

    # Cash that holds its tax (Tim, 2026-11-13): nobody makes change in
    # coins. The box office says so once; a production and a date can each
    # say otherwise. Cards and online sales are never changed by it.
    context "when the box office holds cash's tax included in the price" do
      before do
        TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
        TicketingProfile.for(org).update!(cash_tax: "included")
      end

      it "takes a round $20 a ticket and carves the tax out of it, in the order and in the books" do
        order = door.sell({ general.id.to_s => "2" }, kind: "cash")

        expect([ order.subtotal_cents, order.tax_cents, order.total_cents ]).to eq([ 4_000, 372, 4_000 ])
        expect(TaxLine.where(taxable: order.tickets).pluck(:included).uniq).to eq([ true ])
        expect(ChartOfAccounts.account(org, :door_cash).natural_balance_cents).to eq(4_000)
        expect(ChartOfAccounts.account(org, :ticket_income).natural_balance_cents).to eq(3_628)
        expect(ChartOfAccounts.account(org, :tax_to_remit).natural_balance_cents).to eq(372)
        expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
      end

      it "leaves a card sale as it was: tax on top" do
        order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "1" }, channel: "door_card", at_door: true)
        expect(order.tax_cents).to eq(205)
        expect(TaxLine.where(taxable: order.tickets).pluck(:included).uniq).to eq([ false ])
      end

      it "follows the date's own say first, then the production's, then the box office's" do
        expect(listing.effective_cash_tax).to eq("included")

        listing.update!(cash_tax: "same")
        expect(listing.effective_cash_tax).to eq("same")
        expect(door.sell({ general.id.to_s => "1" }, kind: "cash").total_cents).to eq(2_205)

        listing.update!(cash_tax: nil)
        setup = ProductionTicketing.create!(organization: org, production: listing.production, cash_tax: "same")
        listing.update_columns(production_ticketing_id: setup.id) if listing.has_attribute?(:production_ticketing_id)
        expect(listing.reload.effective_cash_tax).to eq(listing.production_ticketing ? "same" : "included")
      end
    end

    it "prices cash like any other sale unless the box office says otherwise" do
      TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
      expect(TicketingProfile.for(org).cash_tax).to eq("same")
      expect(listing.cash_tax_mode).to be_nil
      expect(door.sell({ general.id.to_s => "1" }, kind: "cash").total_cents).to eq(2_205)
    end

    it "comps for free: nothing in the books, counted as comped, not sold, and they're in" do
      order = door.sell({ general.id.to_s => "2" }, kind: "comp")
      expect([ order.channel, order.money_path, order.total_cents ]).to eq([ "comp", "none", 0 ])
      expect(JournalEntry.where(source: order)).to be_empty
      expect(door.counts).to eq(checked_in: 2, sold: 0, comped: 2, available: 8, left: { general.id => 8 })
    end

    it "won't sell past the seats, or for a canceled show" do
      sold_order(9)
      expect { door.sell({ general.id.to_s => "2" }, kind: "cash") }.to raise_error(TicketCheckout::Error, /more than the seats left/)
      expect { door.sell({}, kind: "cash") }.to raise_error(TicketCheckout::Error, /at least one/)

      listing.update!(status: "canceled")
      expect { door.sell({ general.id.to_s => "1" }, kind: "cash") }.to raise_error(TicketCheckout::Error, /canceled/)
    end
  end

  # Before the door opens it's presale (Tim, 2026-10-23): a named buyer with
  # an email, what's on sale online at its online price, nobody checked in,
  # the refund policy kept, their tickets emailed, and the books holding the
  # sale for the show like an online one.
  describe "#sell before the door opens" do
    include ActiveJob::TestHelper

    let(:listing) { create(:ticket_listing, organization: org, show: create(:show, production: create(:production, organization: org), date_and_time: 4.days.from_now)) }

    it "sells cash ahead: on the list, not checked in, and in the books as a sale for an upcoming show" do
      door_only = listing.ticket_tiers.create!(name: "Walk-up", price_cents: 2_500, quantity: 10, sells_at: "door")
      expect { door.sell({ door_only.id.to_s => "1" }, kind: "cash", buyer_name: "Ana", buyer_email: "ana@example.com") }
        .to raise_error(TicketCheckout::Error, /isn't on sale|at least one/)

      order = nil
      expect { order = door.sell({ general.id.to_s => "2" }, kind: "cash", buyer_name: "Ana Lopez", buyer_email: " Ana@Example.com ") }
        .to have_enqueued_job(TicketOrderConfirmationJob)
      expect([ order.channel, order.buyer_name, order.buyer_email ]).to eq([ "door_cash", "Ana Lopez", "ana@example.com" ])
      expect(order.tickets.pluck(:status).uniq).to eq([ "valid" ])
      expect(order.refund_policy).to be_present
      expect(door.counts).to include(checked_in: 0, sold: 2, left: { general.id => 8 })

      expect(ChartOfAccounts.account(org, :door_cash).natural_balance_cents).to eq(4_000)
      expect(ChartOfAccounts.account(org, :ticket_income).natural_balance_cents).to eq(0)
      expect(ChartOfAccounts.account(org, :advance_ticket_sales).natural_balance_cents).to eq(4_000)
      expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)

      # The day after the show it's income, as online sales are.
      TicketMoneyRelease.release!(listing, at: listing.show.date_and_time + 1.day)
      expect(ChartOfAccounts.account(org, :ticket_income).natural_balance_cents).to eq(4_000)
      expect(ChartOfAccounts.account(org, :advance_ticket_sales).natural_balance_cents).to eq(0)
    end

    it "asks for a name and a valid email, as online presale does" do
      expect { door.sell({ general.id.to_s => "1" }, kind: "cash", buyer_name: "Ana") }.to raise_error(TicketCheckout::Error, /name and a valid email/)
      expect { door.sell({ general.id.to_s => "1" }, kind: "comp", buyer_email: "ana@example.com") }.to raise_error(TicketCheckout::Error, /name and a valid email/)
      expect { door.sell({ general.id.to_s => "1" }, kind: "cash", buyer_name: "Ana", buyer_email: "not-an-email") }.to raise_error(TicketCheckout::Error, /email/)
      expect(TicketOrder.count).to eq(0)
    end

    it "comps ahead without checking them in, and sends their tickets" do
      order = door.sell({ general.id.to_s => "1" }, kind: "comp", buyer_name: "Guest", buyer_email: "guest@example.com")
      expect(order.tickets.pluck(:status)).to eq([ "valid" ])
      expect(enqueued_jobs.map { |job| job["job_class"] }).to include("TicketOrderConfirmationJob")
    end

    it "says when nothing's on sale for the date yet" do
      listing.update!(on_sale_at: 2.days.from_now)
      expect { door.sell({ general.id.to_s => "1" }, kind: "cash", buyer_name: "Ana", buyer_email: "ana@example.com") }
        .to raise_error(TicketCheckout::Error, /Nothing's on sale for this date yet/)
    end
  end
end
