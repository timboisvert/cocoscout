# frozen_string_literal: true

require "rails_helper"

# Donations (Tim, 2026-12-08): a gift on its own line, never the price of
# getting in. It counts as one paid ticket (our 50¢ and the card processing
# at cost), whoever gives can choose to cover both, and the whole of what
# they pay is the gift: income in the books on the day it is given.
RSpec.describe Ticketing::Donations do
  let(:org) { create(:organization, :pro) }
  let(:listing) { create(:ticket_listing, organization: org) }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 0, quantity: 300) }
  let(:profile) { TicketingProfile.for(org) }

  before { profile.update!(donations_enabled: true) }

  def checkout(count = 2, tier: general)
    TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => count.to_s })
  end

  def books(source, kind = "sale")
    JournalEntry.where(source: source, kind: kind).order(:id).last.journal_lines.includes(:ledger_account)
                .to_h { |line| [ line.ledger_account.key.to_sym, line.amount_cents ] }
  end

  describe "what a gift costs (TicketDonation.quote)" do
    it "takes the fees out of a gift nobody covered: $20.00 online leaves $18.62" do
      quote = TicketDonation.quote(amount_cents: 2_000)
      expect(quote.to_h).to eq(total_cents: 2_000, platform_fee_cents: 50, processing_cents: 88, org_net_cents: 1_862)
    end

    it "rounds a covered gift up to the next whole dollar, or charges the fees to the cent" do
      expect(TicketDonation.quote(amount_cents: 2_000, covered: true, rounding: "dollar").to_h)
        .to eq(total_cents: 2_200, platform_fee_cents: 50, processing_cents: 94, org_net_cents: 2_056)
      expect(TicketDonation.quote(amount_cents: 2_000, covered: true, rounding: "cent").to_h)
        .to eq(total_cents: 2_142, platform_fee_cents: 50, processing_cents: 92, org_net_cents: 2_000)
    end

    it "uses the in-person rate for a card tapped at the door" do
      expect(TicketDonation.quote(amount_cents: 2_000, in_person: true).org_net_cents).to eq(1_881)
      expect(TicketDonation.quote(amount_cents: 2_000, covered: true, in_person: true).to_h)
        .to include(total_cents: 2_200, org_net_cents: 2_076)
    end

    it "adds only its own share of the processing to a charge that already carries tickets" do
      quote = TicketDonation.quote(amount_cents: 2_000, alongside_cents: 5_000)
      expect([ quote.processing_cents, quote.org_net_cents ]).to eq([ 58, 1_892 ])
    end

    it "takes nothing from cash" do
      expect(TicketDonation.quote(amount_cents: 2_000, cash: true).to_h)
        .to eq(total_cents: 2_000, platform_fee_cents: 0, processing_cents: 0, org_net_cents: 2_000)
    end
  end

  describe "on a checkout" do
    it "adds the gift to what the card pays and leaves the tickets as they were" do
      order = checkout
      donation = described_class.set!(order, amount_cents: 2_000, covered: true)
      purchase = order.ticket_purchase.reload

      expect([ donation.total_cents, donation.org_net_cents, donation.channel ]).to eq([ 2_200, 2_056, "checkout" ])
      expect([ order.reload.total_cents, purchase.total_cents, purchase.card_cents ]).to eq([ 0, 2_200, 2_200 ])
    end

    it "changes the gift, and takes it off again" do
      order = checkout
      described_class.set!(order, amount_cents: 2_000, covered: true)
      described_class.set!(order, amount_cents: 5_000)
      expect(order.ticket_purchase.reload.total_cents).to eq(5_000)
      expect(order.ticket_purchase.ticket_donations.count).to eq(1)

      described_class.set!(order, amount_cents: 0)
      expect([ order.ticket_purchase.reload.total_cents, TicketDonation.count ]).to eq([ 0, 0 ])
    end

    it "prices a gift added to paid tickets on top of them, to the cent when the box office says so" do
      profile.update!(donation_cover_rounding: "cent")
      adult = listing.ticket_tiers.create!(name: "Adult", price_cents: 2_500, quantity: 50)
      order = checkout(2, tier: adult)
      tickets = order.total_cents
      donation = described_class.set!(order, amount_cents: 2_000, covered: true)

      expect(donation.org_net_cents).to eq(2_000)
      expect(order.reload.total_cents).to eq(tickets)
      expect(order.ticket_purchase.reload.total_cents).to eq(tickets + donation.total_cents)
    end

    it "refuses an amount under $1.00 or over $10,000.00, and a show that requests none" do
      order = checkout
      expect { described_class.set!(order, amount_cents: 50) }.to raise_error(described_class::Error, /from \$1 to \$10,000/)
      listing.update!(donation_mode: "none")
      expect { described_class.set!(order.reload, amount_cents: 2_000) }.to raise_error(described_class::Error, /aren't requested/)
    end

    it "is given when the checkout is paid: the balance, Donations in the books, and CocoScout's 50¢" do
      order = checkout
      order.update!(buyer_name: "Dana Whitfield", buyer_email: "dana@example.com")
      donation = described_class.set!(order, amount_cents: 2_000, covered: true)
      TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_gift", amount_cents: 2_200)
      donation.reload

      expect([ donation.status, donation.donor_name, donation.donor_email ]).to eq([ "paid", "Dana Whitfield", "dana@example.com" ])
      expect(OrgCashEntry.find_by(source: donation, entry_type: "donation").amount_cents).to eq(2_056)
      expect(books(donation)).to eq(cocoscout_balance: 2_056, ticketing_fees: 144, donation_income: -2_200)
      expect(JournalEntry.where(source: donation).order(:id).last.journal_lines.find { |l| l.ledger_account.key == "donation_income" }.production_id)
        .to eq(listing.production.id)
      ours = CocoScoutLedgerEntry.where(source: donation).pluck(:entry_type, :amount_cents).to_h
      expect(ours.values_at("ticket_fee", "ticket_processing")).to eq([ 50, 94 ])
      expect(order.reload.status).to eq("paid")
    end

    it "is canceled with a checkout that runs out" do
      order = checkout
      donation = described_class.set!(order, amount_cents: 2_000)
      order.ticket_purchase.expire!
      expect(donation.reload.status).to eq("canceled")
    end

    it "is never paid for by a gift certificate" do
      adult = listing.ticket_tiers.create!(name: "Adult", price_cents: 2_500, quantity: 50)
      order = checkout(1, tier: adult)
      # The ticket and our 50¢: with no card for it, no processing.
      tickets = 2_550
      # One that was sold before 1.7 pays like a card.
      certificate = org.ticket_gift_certificates.create!(amount_cents: 10_000, promotional: false)
      described_class.set!(order, amount_cents: 2_000)
      TicketGiftCertificates.apply!(order.ticket_purchase, certificate.code)
      purchase = order.ticket_purchase.reload

      expect(purchase.gift_certificate_cents).to eq(tickets)
      expect(purchase.card_cents).to eq(2_000)
      # The card carries the gift alone now, so it pays the whole processing.
      expect(purchase.ticket_donations.first.org_net_cents).to eq(1_862)
    end

    it "is never taken off by a gift certificate the organization issued (1.7)" do
      adult = listing.ticket_tiers.create!(name: "Adult", price_cents: 2_500, quantity: 50)
      order = checkout(1, tier: adult)
      certificate = org.ticket_gift_certificates.create!(amount_cents: 10_000)
      described_class.set!(order, amount_cents: 2_000)
      TicketGiftCertificates.apply!(order.ticket_purchase, certificate.code)
      purchase = order.ticket_purchase.reload

      # The ticket comes to $0 with no 50 cents; the donation is untouched.
      expect([ order.reload.total_cents, order.certificate_discount_cents, order.platform_fee_cents ]).to eq([ 0, 2_500, 0 ])
      expect([ purchase.gift_certificate_cents, purchase.card_cents ]).to eq([ 0, 2_000 ])
      expect(certificate.reload.remaining_cents).to eq(7_500)
      expect(purchase.ticket_donations.first.org_net_cents).to eq(1_862)
    end
  end

  describe "refunding one" do
    it "returns all of it to the donor; the organization gives back all but our 50¢" do
      order = checkout
      donation = described_class.set!(order, amount_cents: 2_000, covered: true)
      TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_gift", amount_cents: 2_200)
      allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_gift"))
      OrgCashEntry.post!(organization: org, entry_type: "adjustment", amount_cents: 10_000, description: "Float")

      described_class.refund!(donation.reload)
      donation.reload

      expect(Stripe::Refund).to have_received(:create).with(hash_including(payment_intent: "pi_gift", amount: 2_200), anything)
      expect([ donation.status, donation.refunded_cents, donation.refund_org_debit_cents ]).to eq([ "refunded", 2_200, 2_150 ])
      expect(books(donation, "refund")).to eq(cocoscout_balance: -2_150, donation_income: 2_200, ticketing_fees: -50)
      expect(CocoScoutLedgerEntry.find_by(source: donation, entry_type: "ticket_refund").amount_cents).to eq(-50)
    end

    # Its money waits two days before it can be spent, but it's there for its
    # own refund, so one refunded the day it was given needs nothing else.
    it "is refunded the day it was given from its own money, though that money is still waiting" do
      order = checkout
      donation = described_class.set!(order, amount_cents: 2_000, covered: true)
      TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_today", amount_cents: 2_200)
      allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_today"))
      expect(CocoScoutBalance.available_cents(org)).to eq(0)

      described_class.refund!(donation.reload)
      expect(donation.reload.status).to eq("refunded")
    end
  end

  describe "cash at the door" do
    it "is recorded whole, to Door cash, with no fees" do
      donation = described_class.record_cash!(listing: listing, amount_cents: 1_000, by: nil)

      expect([ donation.status, donation.channel, donation.org_net_cents, donation.platform_fee_cents ]).to eq([ "paid", "door_cash", 1_000, 0 ])
      expect(books(donation)).to eq(door_cash: 1_000, donation_income: -1_000)
      expect(OrgCashEntry.where(source: donation)).to be_empty
    end
  end

  describe "on the show's financials" do
    it "is a CocoScout donations line of what the organization keeps, out of the books' other revenue and out of every split" do
      order = checkout
      described_class.set!(order, amount_cents: 2_000, covered: false)
      TicketPurchaseSettlement.settle!(order.ticket_purchase, payment_intent_id: "pi_fin", amount_cents: 2_000)
      cash = described_class.record_cash!(listing: listing, amount_cents: 1_000, by: nil)

      financials = listing.show.reload.show_financials
      expect(financials.normalized_other_revenue_details).to eq([ { "description" => "CocoScout donations", "amount" => 28.62 } ])
      expect(financials.donation_revenue).to eq(28.62)
      expect(financials.tickets_and_products_revenue).to eq(financials.total_revenue.to_f - 28.62)
      expect(BooksOutsidePoster.send(:other_revenue_cents, financials)).to eq(0)

      # The show's Settle up day, which is the day before when it starts before the day does (a run after midnight)
      piece = SettleUp.day(org, SettlementDay.day_for(org, listing.show.date_and_time)).shows.find { |s| s.show == listing.show }
      expect([ piece.donations_cents, piece.other_revenue_cents, piece.in_cents ]).to eq([ 2_862, 0, 2_862 ])
      expect(SettleUp.door_cash_by_listing_ids([ listing.id ])).to eq(listing.id => [ 0, 0, 0, 1_000, 1 ])
      expect(SettleUp.door_cash_donations_for(listing)).to eq([ 1_000, 1 ])

      described_class.refund!(cash)
      expect(financials.reload.normalized_other_revenue_details).to eq([ { "description" => "CocoScout donations", "amount" => 18.62 } ])
    end
  end

  describe "the donation page" do
    it "opens a checkout with no show, and settles like any other" do
      purchase = described_class.start_page!(organization: org, amount_cents: 5_000, covered: true)
      donation = purchase.ticket_donations.first
      expect([ purchase.total_cents, donation.channel, donation.total_cents ]).to eq([ 5_300, "page", 5_300 ])

      donation.update!(donor_name: "Priya Raman", donor_email: "priya@example.com")
      TicketPurchaseSettlement.settle!(purchase, payment_intent_id: "pi_page", amount_cents: 5_300)
      expect(donation.reload.status).to eq("paid")
      expect(books(donation)).to eq(cocoscout_balance: 5_066, ticketing_fees: 234, donation_income: -5_300)
      mail = TicketDonationMailer.thank_you(donation)
      expect(mail.to).to eq([ "priya@example.com" ])
      expect(mail.subject).to eq("Thank you for your donation to #{org.name}")
      expect(mail.body.encoded).to include("Hi Priya", "$53.00")
      expect(mail.body.encoded).not_to include("501(c)(3)")
    end

    it "is closed when the box office has no donation page" do
      profile.update!(donation_page: false)
      expect { described_class.start_page!(organization: org, amount_cents: 5_000) }.to raise_error(described_class::Error)
    end
  end

  describe "the thank-you" do
    it "carries the tax sentence, with the EIN, only for a gift given while the organization said it is a 501(c)(3)" do
      org.nonprofit_status.answer!(true, details: { kind: "c3" }, payer: { legal_name: "Lakeview Repertory Inc.", ein: "367104821" })
      purchase = described_class.start_page!(organization: org, amount_cents: 2_000)
      donation = purchase.ticket_donations.first
      donation.update!(donor_name: "Dana Whitfield", donor_email: "dana@example.com")
      TicketPurchaseSettlement.settle!(purchase, payment_intent_id: "pi_tax", amount_cents: 2_000)

      body = TicketDonationMailer.thank_you(donation.reload).body.encoded
      expect(body).to include("Lakeview Repertory Inc. is a 501(c)(3) organization, EIN 36-7104821.")
      expect(body).to include("No goods or services were provided in exchange for this donation.")
      expect(donation.receipt_sent_at).to be_present
    end
  end

  describe DonationSettings do
    it "uses the box office's, then the production's own, then the date's own" do
      profile.update!(donation_heading: "Support us", donation_amounts: [ 500, 1_500 ])
      expect(described_class.for(listing).then { |s| [ s.heading, s.amounts, s.source, s.requested? ] })
        .to eq([ "Support us", [ 500, 1_500 ], :box_office, true ])

      listing.update!(donation_mode: "request", donation_heading: "Tonight is our gift", donation_amounts: [ 1_000 ], donation_cover_rounding: "cent")
      own = described_class.for(listing)
      expect([ own.heading, own.amounts, own.rounding, own.source ]).to eq([ "Tonight is our gift", [ 1_000 ], "cent", :date ])

      listing.update!(donation_mode: "none")
      expect(described_class.for(listing).requested?).to be(false)
    end

    it "requests nothing while the box office has donations off" do
      profile.update!(donations_enabled: false)
      listing.update!(donation_mode: "request")
      expect(described_class.for(listing).requested?).to be(false)
    end
  end
end
