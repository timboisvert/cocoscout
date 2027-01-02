# frozen_string_literal: true

require "rails_helper"

# 1.7: a gift certificate the organization issued is a discount, not money
# owed. It comes off the tickets' prices, so tax is on what the buyer pays
# and a ticket it brings to $0 carries no 50 cents; nothing is in Books
# until it's used, and then "Certificates used" says so.
RSpec.describe TicketGiftCertificates, "as a discount" do
  let(:org) { create(:organization, :pro) }
  let(:production) { create(:production, organization: org, name: "Late Night Cabaret") }
  let(:show) { create(:show, production: production, date_and_time: 10.days.from_now.change(hour: 22)) }
  let(:listing) { create(:ticket_listing, organization: org, show: show) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }
  let(:ten) { org.ticket_gift_certificates.create!(amount_cents: 1_000, expires_on: 1.year.from_now.to_date) }
  let(:two_tickets) { org.ticket_gift_certificates.create!(tickets_count: 2) }

  def checkout(count = 2)
    TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => count.to_s }).tap do |order|
      order.update!(buyer_name: "Dana Whitfield", buyer_email: "dana@example.com")
    end
  end

  def balance(key)
    ChartOfAccounts.account(org, key).natural_balance_cents
  end

  it "is promotional unless money was paid for it, and says so on its front" do
    expect(ten).to be_promotional
    expect(ten.front_words).to eq([ "PROMOTIONAL", "EXPIRES #{ten.expires_on.strftime('%B %-d, %Y').upcase}" ])
    expect(two_tickets.front_words).to eq([ "PROMOTIONAL" ])
    expect([ two_tickets.worth_words, two_tickets.left_words, two_tickets.amount_cents ]).to eq([ "2 tickets", "2 tickets", 0 ])
    sold = org.ticket_gift_certificates.create!(amount_cents: 5_000, paid_cents: 5_000, paid_into: "bank")
    expect([ sold.promotional?, sold.front_words ]).to eq([ false, [] ])
  end

  it "posts nothing to Books when one is issued" do
    expect { ten }.not_to change(JournalEntry, :count)
  end

  it "takes an amount off the tickets, so fees and the total follow, and the card pays all of what's left" do
    order = checkout # 2 × $20; buyer pays fees
    full = order.total_cents
    described_class.apply!(order.ticket_purchase, ten.code)
    order.reload
    purchase = order.ticket_purchase

    expect([ order.discount_cents, order.certificate_discount_cents, order.gift_certificate_cents ]).to eq([ 1_000, 1_000, 0 ])
    # $30 of tickets and two 50 cents, grossed up for processing.
    expect(order.total_cents).to eq(TicketPricing.gross_up(3_100))
    expect(order.total_cents).to be < full
    expect([ purchase.total_cents, purchase.card_cents ]).to eq([ order.total_cents ] * 2)
    expect(order.org_net_cents).to eq(3_000)
    expect(ten.reload.remaining_cents).to eq(0)
    expect(ten.redemptions.held.sole.amount_cents).to eq(1_000)
  end

  it "brings as many tickets to $0 as it can, and a $0 ticket carries no 50 cents" do
    twenty = org.ticket_gift_certificates.create!(amount_cents: 2_000)
    order = checkout
    described_class.apply!(order.ticket_purchase, twenty.code)
    order.reload

    expect(order.tickets.map { |t| t.price_cents - t.discount_cents }.sort).to eq([ 0, 2_000 ])
    expect(order.platform_fee_cents).to eq(50)
    expect(order.total_cents).to eq(TicketPricing.gross_up(2_050))
  end

  it "keeps what it doesn't use for next time" do
    fifty = org.ticket_gift_certificates.create!(amount_cents: 5_000)
    order = checkout(1)
    described_class.apply!(order.ticket_purchase, fifty.code)

    expect(order.reload.total_cents).to eq(0)
    expect(fifty.reload.remaining_cents).to eq(3_000)
    expect(fifty.status_words).to eq("$30.00 left")
  end

  it "charges sales tax on what the buyer pays" do
    rate = org.tax_rates.create!(name: "State", rate_bps: 1_000, jurisdiction: "state")
    org.tax_rules.create!(money_kind: "tickets", mode: "added", tax_rate_ids: [ rate.id ])
    order = checkout # 2 × $20, 10% added on top: $4.00
    expect(order.tax_cents).to eq(400)
    described_class.apply!(order.ticket_purchase, ten.code)

    expect(order.reload.tax_cents).to eq(300)
    expect(order.tickets.sum(&:tax_cents)).to eq(300)
  end

  it "in tickets, brings that many tickets to $0, the dearest first" do
    vip = listing.ticket_tiers.create!(name: "VIP", price_cents: 4_000, quantity: 5)
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "2", vip.id.to_s => "1" })
    described_class.apply!(order.ticket_purchase, two_tickets.code)
    order.reload

    expect(order.tickets.map(&:certificate_discount_cents).sort).to eq([ 0, 2_000, 4_000 ])
    expect([ order.certificate_discount_cents, order.platform_fee_cents ]).to eq([ 6_000, 50 ])
    expect(two_tickets.reload.remaining_tickets).to eq(0)
    redemption = two_tickets.redemptions.held.sole
    expect([ redemption.tickets_count, redemption.amount_cents ]).to eq([ 2, 6_000 ])
  end

  it "keeps a ticket certificate's other tickets when the order has fewer" do
    order = checkout(1)
    described_class.apply!(order.ticket_purchase, two_tickets.code)

    expect(order.reload.total_cents).to eq(0)
    expect([ two_tickets.reload.remaining_tickets, two_tickets.status_words ]).to eq([ 1, "1 ticket left" ])
  end

  it "comes off again, and the checkout is what it was" do
    order = checkout
    full = order.total_cents
    described_class.apply!(order.ticket_purchase, ten.code)
    described_class.remove!(order.ticket_purchase)
    order.reload

    expect([ order.total_cents, order.discount_cents, order.certificate_discount_cents, order.ticket_gift_certificate_id ]).to eq([ full, 0, 0, nil ])
    expect(order.tickets.sum(&:certificate_discount_cents)).to eq(0)
    expect(ten.reload.remaining_cents).to eq(1_000)
    expect(ten.redemptions.sole.status).to eq("released")
  end

  it "refuses an expired certificate by its date, and a voided one like a wrong code" do
    ten.update!(expires_on: Date.yesterday)
    order = checkout
    expect { described_class.apply!(order.ticket_purchase, ten.code) }
      .to raise_error(described_class::Error, "This certificate expired on #{Date.yesterday.strftime('%B %-d, %Y')}.")
    two_tickets.update!(voided_at: Time.current)
    expect { described_class.apply!(order.ticket_purchase, two_tickets.code) }.to raise_error(described_class::Error, described_class::WRONG_CODE)
  end

  it "gives back what a hold held when the hold runs out" do
    order = checkout
    described_class.apply!(order.ticket_purchase, two_tickets.code)
    order.ticket_purchase.expire!

    expect(two_tickets.reload.remaining_tickets).to eq(2)
  end

  describe "when the order is paid" do
    it "names the discount in Books, with the tickets' income, and nothing is owed on it" do
      order = checkout
      described_class.apply!(order.ticket_purchase, ten.code)
      order.reload
      TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_test", amount_cents: order.ticket_purchase.card_cents)
      order.reload

      expect(order).to be_paid
      expect(ten.redemptions.sole.status).to eq("redeemed")
      expect(balance(:certificates_used)).to eq(-1_000) # against income
      expect(balance(:ticket_income)).to eq(1_000)
      expect(balance(:advance_ticket_sales)).to eq(3_000)
      expect(balance(:gift_certificates_outstanding)).to eq(0)
      expect(OrgCashEntry.where(source: order, entry_type: "ticket_sale").sum(:amount_cents)).to eq(order.org_net_cents)
    end

    it "settles an order it brought to $0 with no money moving, and Books still names it" do
      order = checkout
      described_class.apply!(order.ticket_purchase, two_tickets.code)
      order.reload
      expect(order.total_cents).to eq(0)
      TicketPurchaseSettlement.settle!(order.ticket_purchase)

      expect(order.reload).to be_paid
      expect(OrgCashEntry.where(source: order).count).to eq(0)
      expect([ balance(:certificates_used), balance(:ticket_income) ]).to eq([ -4_000, 4_000 ])
    end

    it "puts a refunded ticket's part back on the certificate, and takes it back out of Books" do
      order = checkout
      described_class.apply!(order.ticket_purchase, two_tickets.code)
      TicketPurchaseSettlement.settle!(order.ticket_purchase)
      refund = TicketOrderRefund.issue!(order.reload, outside_policy: true, notify: false)

      expect([ refund.certificate_returned_cents, refund.certificate_returned_tickets ]).to eq([ 4_000, 2 ])
      expect(two_tickets.reload.remaining_tickets).to eq(2)
      expect([ balance(:certificates_used), balance(:ticket_income) ]).to eq([ 0, 0 ])
    end
  end
end
