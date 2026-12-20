# frozen_string_literal: true

require "rails_helper"

# Pay what you can (Tim, 2026-12-19): a date sells one ticket, and each
# buyer chooses what they pay for each ticket, at or above the minimum. On
# an all-in page the amount is what the buyer pays, fees inside it, unless
# they choose to cover the fees; the total is always exactly what they chose.
RSpec.describe PayWhatYouCanCheckout do
  let(:org) { create(:organization, :pro) }
  let(:listing) { create(:ticket_listing, organization: org) }
  let!(:tier) { listing.ticket_tiers.create!(name: "Pay what you can", pricing: "pay_what_you_can", price_cents: 500, quantity: 50) }

  before { TicketingProfile.for(org).update!(pwyc_enabled: true) }

  def start(count, **options)
    TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => count }, **options)
  end

  it "holds the tickets at the chosen amount, and the total is exactly what the buyer chose" do
    order = start(2, amount_cents: 2_000)
    box = described_class.new(order)

    expect(order.tickets.pluck(:price_cents)).to eq([ 2_000, 2_000 ])
    expect([ order.total_cents, order.buyer_fee_cents, order.platform_fee_cents ]).to eq([ 4_000, 0, 100 ])
    expect(order.org_net_cents).to eq(4_000 - 100 - TicketPricing.processing_cents(4_000))
    expect(box.state).to eq(:fees)
    expect(box.waiting_words).to eq("Choose one of the two buttons above.")
  end

  it "adds the fees as a fixed price does when the buyer covers them" do
    order = start(1, amount_cents: 2_000)
    TicketCheckout.choose_fees!(order, true)
    order.reload

    expect([ order.total_cents, order.org_net_cents ]).to eq([ 2_142, 2_000 ])
    expect(described_class.new(order).state).to eq(:ready)
  end

  it "asks nothing about fees when the organization absorbs them" do
    listing.update!(fee_mode: "org")
    order = start(1, amount_cents: 2_000)

    expect(described_class.new(order).state).to eq(:ready)
    expect(order.total_cents).to eq(2_000)
  end

  it "adds tax and fees to the amount when prices are shown before them" do
    listing.update!(price_display: "base")
    order = start(1, amount_cents: 2_000)

    expect(order.total_cents).to eq(2_142)
    expect(described_class.new(order).state).to eq(:ready)
  end

  it "refuses an amount under the minimum, and one between a cent and a dollar" do
    expect { start(1, amount_cents: 400) }.to raise_error(TicketCheckout::Error, "Enter an amount of at least $5.00.")
    tier.update!(price_cents: 0)
    expect { start(1, amount_cents: 50) }.to raise_error(TicketCheckout::Error, "Enter $0.00 or an amount of at least $1.00.")
    expect(start(1, amount_cents: 0).total_cents).to eq(0)
  end

  it "holds at the minimum until a buyer who arrived without an amount chooses one" do
    order = start(2)
    expect(described_class.new(order).state).to eq(:choose)
    expect(order.tickets.pluck(:price_cents)).to eq([ 500, 500 ])

    TicketCheckout.choose_amount!(order, 1_500)
    order.reload
    expect(order.tickets.pluck(:price_cents)).to eq([ 1_500, 1_500 ])
    expect(order.total_cents).to eq(3_000)
    expect(described_class.new(order).state).to eq(:fees)
  end

  it "keeps the tax inside an all-in amount" do
    rate = org.tax_rates.create!(name: "Sales tax", rate_bps: 1_025, jurisdiction: "City")
    org.tax_rules.create!(money_kind: "tickets", tax_rate_ids: [ rate.id ], mode: "added")
    order = start(1, amount_cents: 2_000)

    expect(order.total_cents).to eq(2_000)
    expect(order.tickets.first.tax_cents).to eq(186)
  end

  it "reuses a hold only for the same amount" do
    held = start(2, amount_cents: 2_000)
    expect(start(2, amount_cents: 2_000, replacing: held.token)).to eq(held)
    expect(start(2, amount_cents: 3_000, replacing: held.token)).not_to eq(held)
  end

  it "never takes a discount code" do
    order = start(1, amount_cents: 2_000, code: "ANYTHING")
    expect(order.ticket_discount_code).to be_nil
  end

  describe "moving tickets" do
    let(:other) { create(:ticket_listing, organization: org, show: create(:show, production: listing.production, date_and_time: listing.show.date_and_time + 1.day)) }
    let!(:other_tier) { other.ticket_tiers.create!(name: "Pay what you can", pricing: "pay_what_you_can", price_cents: 1_500, quantity: 50) }

    def paid(cents)
      order = start(1, amount_cents: cents)
      order.update!(buyer_name: "Ari Lane", buyer_email: "ari@example.com")
      TicketOrderSettlement.settle!(order, payment_intent_id: "pi_#{order.id}")
      order.reload
    end

    it "keeps what was paid on a Pay what you can date, held to its minimum" do
      plan = TicketOrderExchange.plan(paid(2_000), target: other)
      expect(plan.rows.map { |row| [ row.tier.id, row.price_cents ] }).to eq([ [ other_tier.id, 2_000 ] ])

      expect { TicketOrderExchange.plan(paid(1_000), target: other) }
        .to raise_error(TicketOrderExchange::Error, /has a minimum of \$15\.00, more than the \$10\.00 they paid/)
    end

    it "moves to a fixed-price date by its price, as any move" do
      other_tier.update!(pricing: "fixed", price_cents: 1_200, name: "General")
      plan = TicketOrderExchange.plan(paid(2_000), target: other, chosen_tiers: { tier.id => other_tier.id })
      expect(plan.rows.map(&:price_cents)).to eq([ 1_200 ])
    end
  end

  describe "a group sale" do
    let(:attrs) do
      { name: "Lincoln Park High", contact_name: "Dana Teacher", contact_email: "dana@lphs.test", seat_count: 10, comp_count: 0,
        ticket_tier: tier, due_on: Date.current + 3, release_on: Date.current + 4 }
    end

    before { listing.show.update!(date_and_time: 10.days.from_now) }

    it "asks for the group's price for each seat, held to the minimum" do
      expect { Ticketing::GroupSales.book!(listing, attrs.merge(price_cents: nil), send_invoice: false) }
        .to raise_error(Ticketing::GroupSales::Error, "Enter the group's price for each seat.")
      expect { Ticketing::GroupSales.book!(listing, attrs.merge(price_cents: 400), send_invoice: false) }
        .to raise_error(Ticketing::GroupSales::Error, "The minimum is $5.00 for each seat.")
      expect(Ticketing::GroupSales.book!(listing, attrs.merge(price_cents: 800), send_invoice: false).total_cents).to eq(8_000)
    end
  end

  it "takes no discount code and no pricing rule" do
    code = org.ticket_discount_codes.create!(code: "SAVE5", kind: "fixed", amount_cents: 500)
    expect(code.applies_to?(listing, tier)).to be(false)
    expect(TicketPricing.current_price_cents(listing, tier)).to eq(500)
  end
end
