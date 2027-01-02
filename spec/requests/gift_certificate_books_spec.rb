# frozen_string_literal: true

require "rails_helper"

# A sold gift certificate in Books (the 1.7 plan's "Fix on main first" item
# 2; Tim, 2026-12-13). Since 1.7 nobody pays for a certificate and issuing
# one posts nothing; these are the ones that were sold before: money owed.
# Its value is on Gift certificates outstanding (2230), what was paid into
# the bank or the door cash, and the rest to Marketing. Spending it takes
# 2230 down; voiding it takes what was left off. One with nothing recorded
# posts nothing until its page says what was paid.
RSpec.describe "A gift certificate's sale in Books", type: :request do
  let(:password) { "Password123!" }
  let(:manager) { create(:user, email_address: "tim@example.com", password: password) }
  let(:org) { create(:organization, :pro, name: "Stars & Garters", owner: manager) }
  let(:production) { create(:production, organization: org, name: "Late Night Cabaret") }
  let(:show) { create(:show, production: production, date_and_time: 10.days.from_now.change(hour: 22)) }
  let!(:setup) do
    TicketingProfile.for(org).update!(enabled: true)
    ProductionTicketing.for(production)
  end
  let(:listing) { create(:ticket_listing, organization: org, show: show, slug: "late-night") }
  let!(:general) { listing.ticket_tiers.create!(name: "General", price_cents: 2_000, quantity: 20) }

  before do
    create(:organization_role, :manager, user: manager, organization: org)
    post handle_signin_path, params: { email_address: manager.email_address, password: password }
    get manage_path
  end

  def balance(key) = ChartOfAccounts.account(org, key).natural_balance_cents
  # One that was sold before 1.7: money owed, not promotional.
  def sold(**paid) = org.ticket_gift_certificates.create!(amount_cents: 5_000, promotional: false, **paid)

  it "records one purchased for less than its value: what was paid into the door cash, the rest as Marketing, its value owed" do
    certificate = sold(paid_cents: 4_000, paid_into: "door_cash", paid_on: Date.current)
    expect([ balance(:door_cash), balance(:marketing), balance(:gift_certificates_outstanding) ]).to eq([ 4_000, 1_000, 5_000 ])

    get manage_ticket_gift_certificate_path(certificate)
    expect(Nokogiri::HTML(response.body).at_css("[data-gift-paid]").text.squish)
      .to start_with("$40.00, into the door cash on #{Date.current.strftime('%b %-d, %Y')}. The other $10.00 was given away.")

    # Spending it takes what's owed down, and the books stay balanced.
    order = TicketCheckout.start!(listing: listing, quantities: { general.id.to_s => "1" })
    order.update!(buyer_name: "Dana Whitfield", buyer_email: "dana@example.com")
    TicketGiftCertificates.apply!(order.ticket_purchase, certificate.code)
    TicketPurchaseSettlement.settle!(order.ticket_purchase.reload)
    spent = order.reload.gift_certificate_cents
    expect(spent).to be_positive
    expect(balance(:gift_certificates_outstanding)).to eq(5_000 - spent)
    expect(balance(:gift_certificates_outstanding)).to eq(certificate.reload.remaining_cents)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)

    # Voided, what was left on it comes off, back out of Marketing.
    patch manage_ticket_gift_certificate_void_path(certificate)
    expect(balance(:gift_certificates_outstanding)).to eq(0)
    expect(balance(:marketing)).to eq(1_000 - certificate.reload.remaining_cents)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
  end

  it "records one given away as Marketing, at its value" do
    certificate = sold(paid_cents: 0, paid_on: Date.current)
    expect([ balance(:bank), balance(:marketing), balance(:gift_certificates_outstanding) ]).to eq([ 0, 5_000, 5_000 ])

    get manage_ticket_gift_certificate_path(certificate)
    expect(Nokogiri::HTML(response.body).at_css("[data-gift-paid]").text.squish).to start_with("Given away")
  end

  it "says what's wrong with what was paid: no amount, or more than its value" do
    certificate = sold
    patch manage_ticket_gift_certificate_paid_path(certificate), params: { paid_for: "yes", paid_amount: "" }
    expect(flash[:alert]).to eq("Enter what was paid for it, or choose that it was given away.")

    patch manage_ticket_gift_certificate_paid_path(certificate), params: { paid_for: "yes", paid_amount: "60", paid_into: "bank" }
    expect(flash[:alert]).to eq("What was paid for it can't be more than its value.")
    expect(certificate.reload.paid_cents).to be_nil
  end

  it "records nothing for one issued before, until its page records what was paid, on the day it was paid" do
    certificate = sold(created_at: 20.days.ago)
    expect(JournalEntry.where(source_type: "TicketGiftCertificate")).to be_empty

    get manage_ticket_gift_certificate_path(certificate)
    page = Nokogiri::HTML(response.body)
    expect(page.at_css("[data-gift-paid]").text.squish).to start_with("Not recorded")
    expect(page.at_css("#paid-gift-certificate-#{certificate.id} [data-gift-paid-fields]")).to be_present

    paid_on = 15.days.ago.to_date
    patch manage_ticket_gift_certificate_paid_path(certificate), params: { paid_for: "yes", paid_amount: "50", paid_into: "bank", paid_on: paid_on.iso8601 }
    expect(response).to redirect_to(manage_ticket_gift_certificate_path(certificate))
    expect([ balance(:bank), balance(:marketing), balance(:gift_certificates_outstanding) ]).to eq([ 5_000, 0, 5_000 ])
    expect(JournalEntry.where(source: certificate, kind: "gift_certificate").sole.entry_date).to eq(paid_on)

    # Changed to given away, the entry is restated.
    patch manage_ticket_gift_certificate_paid_path(certificate), params: { paid_for: "no", paid_on: paid_on.iso8601 }
    expect([ balance(:bank), balance(:marketing), balance(:gift_certificates_outstanding) ]).to eq([ 0, 5_000, 5_000 ])
  end

  # 1.7: nobody pays for a certificate the organization issues, so issuing
  # one asks nothing about money and posts nothing, and there's nothing to
  # record on its page.
  it "asks nothing about money when issuing, and posts nothing" do
    get manage_ticket_gift_certificates_path
    expect(Nokogiri::HTML(response.body).at_css("#issue-gift-certificate [data-gift-paid-fields]")).to be_nil

    post manage_ticket_gift_certificates_path, params: { worth: "amount", amount: "50", good_for: "any" }
    certificate = org.ticket_gift_certificates.sole
    expect([ certificate.promotional?, certificate.paid_cents ]).to eq([ true, nil ])
    expect(JournalEntry.count).to eq(0)

    patch manage_ticket_gift_certificate_paid_path(certificate), params: { paid_for: "yes", paid_amount: "50", paid_into: "bank" }
    expect(flash[:alert]).to eq("Nobody pays for a gift certificate, so there's nothing to record.")
    patch manage_ticket_gift_certificate_void_path(certificate)
    expect(JournalEntry.count).to eq(0)
  end
end
