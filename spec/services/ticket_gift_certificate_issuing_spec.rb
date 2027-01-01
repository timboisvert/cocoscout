# frozen_string_literal: true

require "rails_helper"

# The ways a gift certificate is issued besides by hand, a batch, and an
# apology (the 1.7 plan, section 4): a membership's perk and a donor's
# thank-you. Both never expire, and both wait for the person by their email.
RSpec.describe TicketGiftCertificateIssuing do
  include ActiveJob::TestHelper

  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let(:profile) { TicketingProfile.for(org) }

  describe "a membership's perk (TicketGiftCertificates.issue_for_membership!)" do
    let(:level) { org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale", discount_percent: 10) }
    let(:membership) do
      org.ticket_memberships.create!(level: level, holder_name: "Maya Ellis", holder_email: "maya.ellis@example.com", status: "active", paid_at: Time.current,
                                     starts_on: Date.current, ends_on: 1.year.from_now.to_date, price_cents: 12_000, total_cents: 13_708)
    end

    it "issues a certificate in an amount for the member, never expiring, and emails it" do
      certificate = nil
      expect { certificate = TicketGiftCertificates.issue_for_membership!(membership, amount_cents: 1_000) }.to have_enqueued_job(TicketGiftCertificateEmailJob)
      expect(certificate).to have_attributes(amount_cents: 1_000, promotional: true, origin: "membership", source: membership, expires_on: nil,
                                             recipient_name: "Maya Ellis", recipient_email: "maya.ellis@example.com", note: "Member perk: Garter Club", scope: "any")
      expect(certificate.front_words).to eq([ "PROMOTIONAL" ])
      expect(JournalEntry.count).to eq(0)
    end

    it "issues tickets to bring a friend, and each kind once per membership however often it's called" do
      tickets = TicketGiftCertificates.issue_for_membership!(membership, tickets: 2, email: false)
      expect([ tickets.tickets_count, tickets.remaining_tickets, tickets.worth_words ]).to eq([ 2, 2, "2 tickets" ])
      amount = TicketGiftCertificates.issue_for_membership!(membership, amount_cents: 1_000, email: false)

      expect(TicketGiftCertificates.issue_for_membership!(membership, tickets: 2)).to eq(tickets)
      expect(TicketGiftCertificates.issue_for_membership!(membership, amount_cents: 1_000)).to eq(amount)
      expect(org.ticket_gift_certificates.count).to eq(2)

      # A renewal is a membership of its own, so it gets its own.
      renewal = org.ticket_memberships.create!(level: level, holder_name: "Maya Ellis", holder_email: "maya.ellis@example.com", status: "active", paid_at: Time.current,
                                               starts_on: 1.year.from_now.to_date, ends_on: 2.years.from_now.to_date, price_cents: 12_000, total_cents: 13_708, renewed_from: membership)
      expect(TicketGiftCertificates.issue_for_membership!(renewal, tickets: 2, email: false)).not_to eq(tickets)
    end

    it "waits for the member by their email, until it's used up or voided" do
      certificate = TicketGiftCertificates.issue_for_membership!(membership, amount_cents: 1_000, email: false)
      expect(TicketGiftCertificates.waiting_for(org, "Maya.Ellis@example.com ")).to eq([ certificate ])
      expect(TicketGiftCertificates.waiting_for(org, "someone@example.com")).to be_empty
      expect(TicketGiftCertificates.waiting_for(org, nil)).to be_empty

      certificate.update!(voided_at: Time.current)
      expect(TicketGiftCertificates.waiting_for(org, "maya.ellis@example.com")).to be_empty
    end

    it "needs an amount or a number of tickets, never both" do
      expect { TicketGiftCertificates.issue_for_membership!(membership) }.to raise_error(described_class::Error)
      expect { TicketGiftCertificates.issue_for_membership!(membership, amount_cents: 1_000, tickets: 2) }.to raise_error(described_class::Error)
    end
  end

  describe "a donor's thank-you (DonationThanks)" do
    before do
      profile.update!(donations_enabled: true, donation_page: true, donation_thanks_enabled: true)
      org.donation_thank_yous.create!(floor_cents: 10_000, amount_cents: 1_000)
      org.donation_thank_yous.create!(floor_cents: 25_000, tickets_count: 2)
      org.nonprofit_status.answer!(true, details: { kind: "c3" }, payer: { legal_name: "Lakeview Repertory Inc.", ein: "367104821" })
      listing = create(:ticket_listing, organization: org, show: create(:show, production: create(:production, organization: org), date_and_time: 10.days.from_now))
      listing.ticket_tiers.create!(name: "General", price_cents: 2_200, quantity: 50)
      listing.ticket_tiers.create!(name: "Balcony", price_cents: 1_500, quantity: 50)
    end

    def give(cents, email: "dana@example.com")
      purchase = Ticketing::Donations.start_page!(organization: org, amount_cents: cents)
      donation = purchase.ticket_donations.first
      donation.update!(donor_name: "Dana Whitfield", donor_email: email)
      TicketPurchaseSettlement.settle!(purchase, payment_intent_id: "pi_#{cents}", amount_cents: purchase.total_cents)
      donation.reload
    end

    it "issues the thank-you for the highest amount the donation reaches, and the receipt states its value" do
      donation = give(25_000)
      certificate = org.ticket_gift_certificates.sole
      expect(certificate).to have_attributes(origin: "donation", source: donation, tickets_count: 2, expires_on: nil, promotional: true,
                                             recipient_email: "dana@example.com", stated_value_cents: 4_400)
      # Two tickets at the dearest price on sale, so what's deductible is never overstated.
      expect([ donation.thank_you_value_cents, donation.thank_you_words ]).to eq([ 4_400, "two tickets" ])
      expect(donation.tax_sentence).to eq("Lakeview Repertory Inc. is a 501(c)(3) organization, EIN 36-7104821. " \
                                          "You received two tickets worth $44.00 in return, so $206.00 of your donation may be tax-deductible.")
      body = TicketDonationMailer.thank_you(donation).body.encoded
      expect(body).to include("You received two tickets worth $44.00 in return")
      expect(body).not_to include("No goods or services were provided")
      expect(JournalEntry.where(kind: "gift_certificate")).to be_empty
    end

    it "issues the smaller one for a smaller donation, none under the lowest, and only one per donation" do
      expect(give(5_000).thank_you_value_cents).to eq(0)
      expect(org.ticket_gift_certificates.count).to eq(0)

      donation = give(12_000)
      expect(org.ticket_gift_certificates.sole).to have_attributes(amount_cents: 1_000, tickets_count: nil, source: donation)
      expect(donation.tax_sentence).to include("You received a $10.00 gift certificate worth $10.00 in return, so $110.00 of your donation may be tax-deductible.")
      expect { DonationThanks.issue!(donation) }.not_to change(TicketGiftCertificate, :count)
    end

    it "values tickets at the dearest of the last year when nothing is on sale" do
      TicketListing.where(organization: org).update_all(status: "closed")
      expect(described_class.ticket_value_cents(org, 2)).to eq(4_400)
    end

    it "issues nothing while thank-yous aren't enabled, or when the donor skipped it" do
      profile.update!(donation_thanks_enabled: false)
      expect(give(25_000).tax_sentence).to include("No goods or services were provided in exchange for this donation.")
      profile.update!(donation_thanks_enabled: true)

      purchase = Ticketing::Donations.start_page!(organization: org, amount_cents: 25_000)
      donation = purchase.ticket_donations.first
      donation.update!(donor_name: "Jo March", donor_email: "jo@example.com", thank_you_declined: true)
      TicketPurchaseSettlement.settle!(purchase, payment_intent_id: "pi_skip", amount_cents: purchase.total_cents)
      expect(org.ticket_gift_certificates.count).to eq(0)
    end

    it "refuses a thank-you worth as much as the donation it's for, and two for the same amount" do
      thank_you = org.donation_thank_yous.new(floor_cents: 5_000, amount_cents: 5_000)
      expect(thank_you).not_to be_valid
      expect(thank_you.errors.full_messages).to eq([ "A thank-you has to be worth less than the donation it's for." ])
      expect(org.donation_thank_yous.new(floor_cents: 10_000, amount_cents: 500)).not_to be_valid
    end
  end
end
