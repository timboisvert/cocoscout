# frozen_string_literal: true

require "rails_helper"

# Moving tickets to another date: the buyer keeps their payment and gets new
# tickets; the theater's money, the tax and the books follow the tickets to
# the new show; a cheaper date refunds the difference; a pricier one is
# refused.
RSpec.describe TicketOrderExchange do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro) }
  let(:friday) { create(:ticket_listing, organization: org) }
  let(:saturday) { create(:ticket_listing, organization: org, show: create(:show, production: friday.production)) }
  let!(:general) { friday.ticket_tiers.create!(name: "General", price_cents: 2_000) }
  let!(:saturday_general) { saturday.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 10) }
  let(:manager) { create(:user) }

  before do
    friday.show.update!(date_and_time: 5.days.from_now.change(hour: 19, min: 30))
    saturday.show.update!(date_and_time: 6.days.from_now.change(hour: 20))
    allow(Stripe::Refund).to receive(:create).and_return(double("refund", id: "re_1"))
  end

  def sold(count, listing: friday, tier: general, intent: "pi_sale")
    order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => count.to_s })
    order.update!(buyer_name: "Avery Buyer", buyer_email: "avery@example.com")
    TicketOrderSettlement.settle!(order, payment_intent_id: intent)
    order.reload
  end

  def advance_for(listing)
    account = ChartOfAccounts.account(org, :advance_ticket_sales)
    -JournalLine.where(ledger_account_id: account.id, show_id: listing.show_id).sum(:amount_cents)
  end

  it "moves the whole order: new tickets, the money and the books follow" do
    order = sold(2) # $42.53; the theater keeps $40.00
    old_codes = order.tickets.pluck(:code)

    exchange = nil
    expect { exchange = described_class.exchange!(order, target: saturday, by: manager) }
      .to have_enqueued_mail(TicketOrderMailer, :moved)
    moved = exchange.to_order

    expect([ order.reload.status, order.tickets.pluck(:status).uniq ]).to eq([ "exchanged", [ "exchanged" ] ])
    expect(moved.attributes.slice("status", "ticket_listing_id", "exchanged_from_id", "org_net_cents", "total_cents", "paid_at"))
      .to eq("status" => "paid", "ticket_listing_id" => saturday.id, "exchanged_from_id" => order.id,
             "org_net_cents" => 4_000, "total_cents" => 4_253, "paid_at" => order.paid_at)
    expect(moved.payment_intent_id).to eq("pi_sale")
    expect(moved.tickets.pluck(:status, :ticket_tier_id)).to all(eq([ "valid", saturday_general.id ]))
    expect(moved.tickets.pluck(:code) & old_codes).to be_empty
    expect(exchange.moved_cents).to eq(4_000)

    # Seats, numbers, money and books all say Saturday now.
    expect([ friday.inventory.sold, saturday.inventory.sold ]).to eq([ 0, 2 ])
    stats = Ticketing::ListingStats.for([ friday, saturday ])
    expect([ stats[friday.id].net_cents, stats[saturday.id].net_cents ]).to eq([ 0, 4_000 ])
    expect(OrgCashEntry.balance_cents(org)).to eq(4_000)
    expect(TicketBalance.summary(org).upcoming_cents).to eq(4_000)
    expect([ advance_for(friday), advance_for(saturday) ]).to eq([ 0, 4_000 ])
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
    expect(BooksReconciliation.check(org)).to be_empty
    expect(friday.show.reload.show_financials.ticket_sales_lines).to be_empty
    expect(saturday.show.reload.show_financials.ticket_sales_lines.sole.tickets_sold).to eq(2)

    # The payment's own webhook arriving again changes nothing.
    TicketOrderSettlement.settle!(order.reload, payment_intent_id: "pi_sale")
    expect(order.reload.status).to eq("exchanged")

    # Refunding the moved order gives everything back from the one payment.
    refund = TicketOrderRefund.issue!(moved)
    expect(Stripe::Refund).to have_received(:create).with(hash_including(payment_intent: "pi_sale", amount: 4_253), anything)
    expect(refund.org_debit_cents).to eq(4_153)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
    expect(advance_for(saturday)).to eq(0)
  end

  it "keeps the money held for the new date when the old one happens first" do
    order = sold(1)
    described_class.exchange!(order, target: saturday, email_them: false)

    travel_to(friday.show.date_and_time + 2.days) do
      TicketMoneyRelease.release!(friday.reload)
      expect(TicketBalance.summary(org).upcoming_cents).to eq(2_000)
      expect(TicketBalance.available_cents(org)).to eq(0)
    end
  end

  it "moves some tickets, splitting the fees so none come back twice" do
    order = sold(2) # $2.53 of fees
    first, second = order.tickets.order(:id).to_a

    exchange = described_class.exchange!(order, target: saturday, ticket_ids: [ first.id ], email_them: false)
    expect([ order.reload.status, exchange.fees_cents, exchange.moved_cents ]).to eq([ "paid", 126, 2_000 ])

    left = TicketOrderRefund.issue!(order, ticket_ids: [ second.id ])
    moved = TicketOrderRefund.issue!(exchange.to_order)
    expect([ left.amount_cents, moved.amount_cents ]).to eq([ 2_127, 2_126 ])
    expect(OrgCashEntry.balance_cents(org)).to eq(4_000 - left.org_debit_cents - moved.org_debit_cents)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
  end

  it "refunds the difference for a cheaper ticket type, and needs a pricier one's difference settled" do
    student = saturday.ticket_tiers.create!(name: "Student", price_cents: 1_500)
    vip = saturday.ticket_tiers.create!(name: "VIP", price_cents: 3_000)
    order = sold(2)

    expect(described_class.plan(order, target: saturday, chosen_tiers: { general.id => vip.id }).upgrade_cents).to eq(2_000)
    expect { described_class.exchange!(order, target: saturday, chosen_tiers: { general.id => vip.id }) }
      .to raise_error(described_class::Error, /The new tickets cost \$20\.00 more\. Choose how that is paid/)
    expect(order.reload.status).to eq("paid")

    exchange = described_class.exchange!(order, target: saturday, chosen_tiers: { general.id => student.id.to_s }, by: manager)
    expect(exchange.difference_cents).to eq(1_000)
    expect(Stripe::Refund).to have_received(:create).with(hash_including(payment_intent: "pi_sale", amount: 1_000), anything)
    moved = exchange.to_order
    expect(exchange.ticket_refund.attributes.slice("ticket_order_id", "amount_cents", "org_debit_cents", "ticket_ids"))
      .to eq("ticket_order_id" => moved.id, "amount_cents" => 1_000, "org_debit_cents" => 1_000, "ticket_ids" => [])
    expect(moved.tickets.pluck(:price_cents).uniq).to eq([ 1_500 ])
    expect(Ticketing::ListingStats.of(saturday).net_cents).to eq(3_000)
    expect(advance_for(saturday)).to eq(3_000)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
    expect(BooksReconciliation.check(org)).to be_empty
  end

  it "moves the tax with the tickets, onto the new show's report" do
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    order = sold(1)
    exchange = described_class.exchange!(order, target: saturday, email_them: false)

    expect(exchange.to_order.tickets.sole.tax_lines.sum(:tax_cents)).to eq(205)
    expect(TaxLine.where(taxable: order.tickets.sole).sum(:tax_cents)).to eq(0)
    expect(BooksReconciliation.check(org)).to be_empty
    by_event = TicketTaxReport.new(org, from: Date.current, to: 1.month.from_now.to_date, basis: "event")
    expect(by_event.total_net_cents).to eq(205)
  end

  it "won't move what can't move" do
    order = sold(2)
    # Their own date is for another ticket type: there's no default.
    expect { described_class.plan(order, target: friday) }.to raise_error(described_class::Error, /Choose the ticket type General tickets become/)
    other = create(:ticket_listing, organization: org)
    other.ticket_tiers.create!(name: "General", price_cents: 2_000)
    expect { described_class.plan(order, target: other) }.to raise_error(described_class::Error, /another date/)

    saturday_general.update!(quantity: 1)
    expect { described_class.exchange!(order, target: saturday) }.to raise_error(described_class::Error, /General has only 1 seat left/)
    expect(order.reload.status).to eq("paid")

    TicketDoor.new(friday, manager).check_in_order(order)
    expect { described_class.plan(order.reload, target: saturday) }.to raise_error(described_class::Error, /Choose the tickets/)
  end

  # Tim, 2026-12-28: the first email's QR code still works, as the ticket
  # that replaced it, so nobody holding it is turned away.
  it "scans a moved ticket's old code as the ticket that replaced it" do
    order = sold(1)
    old = order.tickets.sole
    moved = described_class.exchange!(order, target: saturday, email_them: false).to_order.tickets.sole
    expect([ old.reload.replaced_by, old.current, Ticket.scanned(old.code) ]).to eq([ moved, moved, moved ])

    # On the old date it names the date the ticket is for now.
    expect(TicketDoor.new(friday, manager).check_in(old.code).message).to start_with("This ticket is for #{saturday.display_title}")
    result = TicketDoor.new(saturday, manager).check_in(old.code)
    expect([ result.kind, result.ticket, moved.reload.status ]).to eq([ :admitted, moved, "checked_in" ])
    expect(TicketDoor.new(saturday, manager).check_in(moved.code).kind).to eq(:already)
  end

  it "still says an old ticket moved when nothing names its replacement" do
    order = sold(1)
    described_class.exchange!(order, target: saturday, email_them: false)
    order.tickets.update_all(replaced_by_id: nil)
    result = TicketDoor.new(friday, manager).check_in(order.tickets.sole.code)
    expect(result.message).to eq("This ticket moved to another date")
  end

  it "follows a ticket replaced twice, and lists every earlier code for the saved guest list" do
    upgraded = friday.ticket_tiers.create!(name: "Student", price_cents: 1_500)
    order = sold(1)
    first = order.tickets.sole
    second = described_class.exchange!(order, target: friday, chosen_tiers: { general.id => upgraded.id }, email_them: false).to_order.tickets.sole
    saturday.ticket_tiers.create!(name: "Student", price_cents: 1_500)
    third = described_class.exchange!(second.ticket_order, target: saturday, email_them: false).to_order.tickets.sole

    expect([ first.reload.current, second.reload.current ]).to eq([ third, third ])
    expect(Ticket.earlier_codes([ third.id ])).to eq({ third.id => [ second.code, first.code ] })
    expect(TicketDoor.new(saturday, manager).check_in(first.code).kind).to eq(:admitted)
  end
  # Tim, 2026-10-29: he comped a Splatter Zone ticket for Mystery Machine
  # Bloody Bodies when he meant General Admission, and had to cancel and comp
  # again. The same date is a target too, for another ticket type.
  describe "another ticket type on the same date" do
    let!(:splatter) { friday.ticket_tiers.create!(name: "Splatter Zone", price_cents: 4_000, quantity: 2) }
    let!(:student) { friday.ticket_tiers.create!(name: "Student", price_cents: 1_500) }

    def comped(tier, count = 1)
      guest = TicketComps::Guest.new(name: "Dana Scully", email: "dana@example.com", tier: tier, quantity: count)
      TicketComps.give!(friday, [ guest ], by: manager, email_them: false).first
    end

    it "offers the order's own date" do
      order = sold(1)
      expect(described_class.targets(order)).to eq([ friday, saturday ])
      friday.show.update!(date_and_time: 1.day.ago)
      expect(described_class.targets(order.reload)).to eq([ friday, saturday ])
    end

    it "moves a comp to any type, still free, with no money and an email that says what changed" do
      order = comped(splatter)
      exchange = nil
      perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob) do
        exchange = described_class.exchange!(order, target: friday, chosen_tiers: { splatter.id => general.id }, by: manager)
      end

      moved = exchange.to_order
      expect(moved.attributes.slice("ticket_listing_id", "channel", "money_path", "status", "exchanged_from_id"))
        .to eq("ticket_listing_id" => friday.id, "channel" => "comp", "money_path" => "none", "status" => "paid", "exchanged_from_id" => order.id)
      expect(moved.tickets.pluck(:ticket_tier_id, :price_cents, :discount_cents, :status)).to eq([ [ general.id, 2_000, 2_000, "valid" ] ])
      expect(moved.slice(:subtotal_cents, :discount_cents, :total_cents)).to eq("subtotal_cents" => 2_000, "discount_cents" => 2_000, "total_cents" => 0)
      expect([ order.reload.status, order.tickets.pluck(:status) ]).to eq([ "exchanged", [ "exchanged" ] ])
      expect(exchange.difference_cents).to eq(0)
      expect(Stripe::Refund).not_to have_received(:create)
      expect(OrgCashEntry.where(organization: org)).to be_empty
      expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
      expect([ friday.inventory.sold(tier: splatter), friday.inventory.sold(tier: general) ]).to eq([ 0, 1 ])

      mail = ActionMailer::Base.deliveries.last
      expect([ mail.to, mail.subject ]).to eq([ [ "dana@example.com" ], "Your new tickets for #{friday.display_title}" ])
      expect(mail.html_part.body.decoded).to include("from Splatter Zone to General", "Same show, same time", "the codes from an earlier email")

      # The pricier way round is free for a comp too.
      back = described_class.exchange!(moved, target: friday, chosen_tiers: { general.id => splatter.id }, email_them: false)
      expect(back.to_order.tickets.pluck(:ticket_tier_id, :price_cents, :discount_cents)).to eq([ [ splatter.id, 4_000, 4_000 ] ])
    end

    it "offers only types with seats for them, counting back the seats they give up" do
      order = comped(general, 2)
      comped(splatter, 1)
      expect(described_class.seats_left(friday, order.tickets.to_a)).to include(splatter.id => 1, general.id => nil)
      expect { described_class.plan(order, target: friday, chosen_tiers: { general.id => splatter.id }) }
        .to raise_error(described_class::Error, /Splatter Zone has only 1 seat left/)

      comped(splatter, 1)
      expect { described_class.plan(order, target: friday, chosen_tiers: { general.id => splatter.id }, ticket_ids: [ order.tickets.first.id ]) }
        .to raise_error(described_class::Error, /Splatter Zone has no seats left/)

      # A ticket in checkout holds its seat too.
      splatter.update!(quantity: 3)
      TicketCheckout.start!(listing: friday, quantities: { splatter.id.to_s => "1" })
      expect { described_class.plan(order, target: friday, chosen_tiers: { general.id => splatter.id }, ticket_ids: [ order.tickets.first.id ]) }
        .to raise_error(described_class::Error, /Splatter Zone has no seats left/)
    end

    it "swaps two full types on a full show, since each ticket frees the seat the other takes" do
      general.update!(quantity: 1)
      splatter.update!(quantity: 1)
      student.update!(archived_at: Time.current)
      guests = [ general, splatter ].map { |tier| TicketComps::Guest.new(name: "Dana Scully", email: nil, tier: tier, quantity: 1) }
      orders = TicketComps.give!(friday, guests, by: manager, email_them: false)
      order = orders.first
      orders.last.tickets.update_all(ticket_order_id: order.id)
      expect(friday.inventory.remaining).to eq(0)

      exchange = described_class.exchange!(order.reload, target: friday, chosen_tiers: { general.id => splatter.id, splatter.id => general.id }, email_them: false)
      expect(exchange.to_order.tickets.order(:id).pluck(:ticket_tier_id)).to eq([ splatter.id, general.id ])
      expect(friday.inventory.remaining).to eq(0)
    end

    # Tim, 2026-12-28: upgrade someone after they've purchased.
    it "upgrades a paid ticket for money the organization collected, which counts in the show's ticket sales" do
      order = sold(1)
      old = order.tickets.sole
      exchange = described_class.exchange!(order, target: friday, chosen_tiers: { general.id => splatter.id }, by: manager, email_them: false, settle: "collected")

      expect(exchange.attributes.slice("upgrade_cents", "settled", "collected_cents", "difference_cents"))
        .to eq("upgrade_cents" => 2_000, "settled" => "collected", "collected_cents" => 2_000, "difference_cents" => 0)
      now = exchange.to_order.tickets.sole
      # The card side stays what was paid, so a refund gives back only that.
      expect(now.attributes.slice("ticket_tier_id", "price_cents", "discount_cents", "status")).to eq("ticket_tier_id" => splatter.id, "price_cents" => 4_000, "discount_cents" => 2_000, "status" => "valid")
      expect(exchange.to_order.total_cents).to eq(order.total_cents)
      expect(Stripe::Refund).not_to have_received(:create)
      expect(TicketDoor.new(friday, manager).check_in(old.code).ticket).to eq(now)
      expect(friday.show.show_financials.ticket_sales_lines.sole.amount).to eq(40)
      expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
      expect(BooksReconciliation.check(org)).to eq([])
    end

    it "upgrades for no charge, or for the amount typed in" do
      free = described_class.exchange!(sold(1), target: friday, chosen_tiers: { general.id => splatter.id }, email_them: false, settle: "none")
      expect(free.attributes.slice("upgrade_cents", "settled", "collected_cents")).to eq("upgrade_cents" => 2_000, "settled" => "none", "collected_cents" => 0)
      expect(friday.show.show_financials.ticket_sales_lines.sole.amount).to eq(20)

      splatter.update!(quantity: 5)
      part = described_class.exchange!(sold(1, intent: "pi_second"), target: friday, chosen_tiers: { general.id => splatter.id }, email_them: false, settle: "collected", collected_cents: 1_000)
      expect(part.collected_cents).to eq(1_000)
      expect(friday.reload.show.show_financials.ticket_sales_lines.sole.amount).to eq(50)
    end

    it "refunds the difference on a cheaper paid type" do
      order = sold(1)

      exchange = described_class.exchange!(order, target: friday, chosen_tiers: { general.id => student.id }, by: manager, email_them: false)
      expect(exchange.difference_cents).to eq(500)
      expect(Stripe::Refund).to have_received(:create).with(hash_including(amount: 500), anything)
      expect(exchange.to_order.tickets.pluck(:ticket_tier_id, :price_cents)).to eq([ [ student.id, 1_500 ] ])
      expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
      expect(advance_for(friday)).to eq(1_500)
    end

    it "won't change a ticket to the type it already is" do
      order = comped(general)
      expect { described_class.plan(order, target: friday, chosen_tiers: { general.id => general.id }) }
        .to raise_error(described_class::Error, /General tickets are already General/)
    end
  end

  # Kelly's 4-pack (2026-10-10): each ticket is $17.50, its share of $70, so
  # comparing it to one $20 ticket, or to the whole $70 pack, refused the move.
  describe "tickets bought in a bundle" do
    let!(:four_pack) { friday.ticket_tiers.create!(name: "General for 4", price_cents: 7_000, admits: 4, bundle_of_tier_id: general.id) }
    let!(:saturday_four_pack) do
      saturday.ticket_tiers.create!(name: "General for 4", price_cents: 7_000, admits: 4, bundle_of_tier_id: saturday_general.id)
    end

    it "moves into the new date's same bundle, compared by the bundle's price" do
      order = sold(1, tier: four_pack)
      expect(order.tickets.pluck(:price_cents)).to eq([ 1_750 ] * 4)

      exchange = described_class.exchange!(order, target: saturday, by: manager)
      moved = exchange.to_order.tickets

      expect(moved.pluck(:ticket_tier_id, :bundle_tier_id, :price_cents)).to all(eq([ saturday_general.id, saturday_four_pack.id, 1_750 ]))
      expect(exchange.difference_cents).to eq(0)
      expect(Stripe::Refund).not_to have_received(:create)
      expect(saturday.inventory.sold).to eq(4)
      expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
    end

    it "takes the bundle the manager picks, refunds a cheaper one and refuses a pricier one" do
      order = sold(1, tier: four_pack)

      saturday_four_pack.update!(price_cents: 8_000)
      expect { described_class.plan(order, target: saturday, chosen_tiers: { general.id => saturday_four_pack.id }) }
        .to raise_error(described_class::Error, /\$80\.00 on .*more than the \$70\.00 they paid/)

      saturday_four_pack.update!(price_cents: 6_000)
      plan = described_class.plan(order, target: saturday, chosen_tiers: { general.id => saturday_four_pack.id })
      expect(plan.rows.map { |r| [ r.tier, r.bundle_tier, r.price_cents ] }).to all(eq([ saturday_general, saturday_four_pack, 1_500 ]))
      expect(plan.difference_cents).to be_positive
    end

    it "won't put a single ticket into a bundle" do
      order = sold(1)
      expect { described_class.plan(order, target: saturday, chosen_tiers: { general.id => saturday_four_pack.id }) }
        .to raise_error(described_class::Error, /is a bundle/)
    end
  end
end
