# frozen_string_literal: true

require "rails_helper"

# Benefit tickets (1.6, Nonprofits): part of a ticket's price is a
# donation. Allowed by a nonprofit's box office, off by default; with it
# off a ticket type's value does nothing.
RSpec.describe BenefitTickets do
  include ActiveJob::TestHelper

  let(:owner) { create(:user) }
  let(:org) { create(:organization, :pro, owner: owner) }
  let(:listing) { create(:ticket_listing, organization: org) }
  let!(:gala) { listing.ticket_tiers.create!(name: "Gala seat", price_cents: 15_000, benefit_value_cents: 4_000) }
  let!(:plain) { listing.ticket_tiers.create!(name: "Show only", price_cents: 4_000, position: 1) }

  before { allow(Stripe::Refund).to receive(:create).and_return(double("refund", id: "re_1")) }

  def nonprofit!
    org.nonprofit_status.answer!(true, by: owner, details: { kind: "c3" }, payer: { legal_name: "Riverside Players, Inc.", ein: "364471902" })
  end

  def allow!
    nonprofit!
    TicketingProfile.for(org).update!(benefit_tickets_enabled: true)
  end

  def sold(quantities, email: "devon@example.com")
    order = TicketCheckout.start!(listing: listing, quantities: quantities.transform_keys { |tier| tier.id.to_s }.transform_values(&:to_s))
    order.update!(buyer_name: "Devon Whitlock", buyer_email: email)
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_#{SecureRandom.hex(4)}")
    order.reload
  end

  def balance(key) = ChartOfAccounts.account(org, key).natural_balance_cents

  it "is a nonprofit's box office's to allow, and off until it does" do
    expect(described_class.allowed?(org)).to be(false)
    TicketingProfile.for(org).update!(benefit_tickets_enabled: true)
    expect(described_class.allowed?(org)).to be(false)
    nonprofit!
    expect(described_class.allowed?(org)).to be(true)
  end

  it "sells a plain ticket while it is off, whatever the ticket type holds" do
    order = sold({ gala => 1 })
    expect(order.tickets.sole.benefit_value_cents).to be_nil
    expect(described_class.receipt(order)).to be_nil
    expect(balance(:advance_ticket_sales)).to eq(15_000)
    expect(ChartOfAccounts.account(org, :donation_income).natural_balance_cents).to eq(0)
  end

  it "keeps the value on each ticket, and puts the donation part in Donations" do
    allow!
    order = sold({ gala => 2, plain => 1 })

    expect(order.tickets.order(:id).map(&:benefit_value_cents)).to eq([ 4_000, 4_000, nil ])
    expect(described_class.donation_cents(listing)).to eq(22_000)
    expect(balance(:donation_income)).to eq(22_000)
    expect(balance(:advance_ticket_sales)).to eq(34_000 - 22_000)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)

    # The show's own numbers: tickets at their value, the rest a donation, never in a split.
    financials = listing.show.reload.show_financials
    expect(financials.ticket_sales_lines.sole).to have_attributes(tickets_sold: 3, amount: 120)
    expect(TicketSalesSync.kept_cents(financials, TicketSalesSync::DONATIONS_LABEL)).to eq(22_000)

    receipt = described_class.receipt(order)
    expect(receipt).to have_attributes(paid_cents: 30_000, value_cents: 8_000, donation_cents: 22_000)
    expect(receipt.sentence).to eq("Riverside Players, Inc. is a 501(c)(3) organization, EIN 36-4471902. The amount of your payment that is deductible " \
                                   "for federal income tax is limited to $220.00, what you paid less the value of what you received.")
  end

  it "says so in the ticket email" do
    allow!
    order = sold({ gala => 1 })
    body = TicketOrderMailer.confirmation(order).html_part.body.to_s
    expect(body).to include("Part of what you paid is a donation to #{org.name}.", "You paid", "$150.00", "Value of what you received", "$40.00",
                            "Your donation", "$110.00", "is limited to $110.00")
  end

  it "takes the donation back out when the ticket is refunded, before the show and after it" do
    allow!
    first = sold({ gala => 1 })
    second = sold({ gala => 1 }, email: "greta@example.com")
    sold({ plain => 1 }, email: "hal@example.com")
    TicketOrderRefund.issue!(first)
    expect(balance(:donation_income)).to eq(11_000)
    expect(balance(:advance_ticket_sales)).to eq(4_000 + 4_000)

    listing.show.update_columns(date_and_time: 2.days.ago)
    TicketMoneyRelease.release!(listing.reload)
    expect(balance(:advance_ticket_sales)).to eq(0)
    expect(balance(:ticket_income)).to eq(8_000)

    # After the show a refund has to fit in the available balance, which waits on the card money.
    allow(CocoScoutBalance).to receive(:available_cents).and_return(50_000)
    TicketOrderRefund.issue!(second.reload, outside_policy: true)
    expect(balance(:donation_income)).to eq(0)
    expect(balance(:ticket_income)).to eq(4_000)
    expect(balance(:advance_ticket_sales)).to eq(0)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
    expect(described_class.entries(listing).count).to eq(4)
  end

  it "charges sales tax on the value received, never on the donation" do
    allow!
    rate = org.tax_rates.create!(name: "State", rate_bps: 1_000, jurisdiction: "state")
    org.tax_rules.create!(money_kind: "tickets", mode: "added", tax_rate_ids: [ rate.id ])
    expect(TaxCalculator.for_ticket(listing, gala, 15_000).added_cents).to eq(400)
    expect(TaxCalculator.for_ticket(listing, plain, 4_000).added_cents).to eq(400)
    order = sold({ gala => 1 })
    expect([ order.tax_cents, order.tickets.sole.tax_cents ]).to eq([ 400, 400 ])
  end

  it "gives each person a bundle admits the type's value" do
    allow!
    table = listing.ticket_tiers.create!(name: "Table of 8", price_cents: 120_000, admits: 8, bundle_of: gala, position: 2)
    expect(table.benefit_value_cents).to be_nil
    expect([ table.benefit?, table.benefit_received_cents, table.benefit_donation_cents ]).to eq([ true, 32_000, 88_000 ])
    order = sold({ table => 1 })
    expect(order.tickets.pluck(:benefit_value_cents).uniq).to eq([ 4_000 ])
    expect(described_class.receipt(order).donation_cents).to eq(88_000)
  end

  it "needs a value below the price, on a fixed price" do
    gala.benefit_value = "150"
    expect(gala).not_to be_valid
    expect(gala.errors.full_messages).to include("The value of what each buyer receives has to be less than the price, so that part of the price is a donation.")
    gala.benefit_value = "forty"
    expect(gala).not_to be_valid
    gala.benefit_value = " $40.00 "
    expect(gala).to be_valid
    expect(gala.benefit_value_cents).to eq(4_000)
    gala.benefit_value = ""
    expect(gala.benefit_value_cents).to be_nil
  end

  it "puts the donation on the buyer's year-end letter, with any other donation they made" do
    allow!
    TicketingProfile.for(org).update!(enabled: true, donations_enabled: true)
    order = sold({ gala => 1 })
    Ticketing::Donations.record!(organization: org, how: "check", by: owner, amount_cents: 10_000, donor_name: "Devon Whitlock",
                                 donor_email: "Devon@example.com", received_on: Date.current, thank_you: false)
    year = DonorYear.new(org, Date.current.year)
    devon = year.find("devon@example.com")
    expect(devon.lines.map { |line| [ line.words, line.cents ] }).to contain_exactly(
      [ "#{order.ticket_listing.production.name}, less $40.00 received", 11_000 ], [ "General", 10_000 ]
    )
    expect(devon).to have_attributes(count: 2, total_cents: 21_000, name: "Devon Whitlock")
    expect(year.total_cents).to eq(21_000)
  end
end
