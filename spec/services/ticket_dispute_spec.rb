# frozen_string_literal: true

require "rails_helper"

# A disputed charge on something bought without a ticket order (the 1.7
# plan's "Fix on main first", item 4): a membership, a pass (a "They choose"
# season is one), or a course seat. Each is found, its managers hear of it,
# and the amount and Stripe's fee come out of the organization's balance
# as an order's dispute does. A won one brings back the amount, never the fee.
RSpec.describe TicketDispute do
  include ActiveJob::TestHelper

  let(:owner) { create(:user, email_address: "owner@sg.example") }
  let(:org) { create(:organization, :pro, owner: owner) }

  before do
    TicketingProfile.for(org).update!(enabled: true)
    allow(Stripe::PaymentIntent).to receive(:retrieve)
      .and_return(Stripe::PaymentIntent.construct_from(id: "pi_card", latest_charge: { balance_transaction: { fee: 220 } }))
  end

  def dispute(intent, amount, status = "needs_response")
    Stripe::Dispute.construct_from(id: "dp_#{intent}", payment_intent: intent, charge: "ch_#{intent}", amount: amount, status: status)
  end

  def matched(intent)
    row = StripeBalanceTransaction.new(reporting_category: "dispute", refs: { "payment_intent" => intent }, amount_cents: -1)
    StripeTransactionMatcher.apply!(row).matched
  end

  def disputes_won_and_lost(record, intent)
    available = CocoScoutBalance.raw_available_cents(org)
    perform_enqueued_jobs { described_class.handle(dispute(intent, 6_000)) }

    expect(OrgCashEntry.where(source: record, entry_type: "ticket_dispute").sum(:amount_cents)).to eq(-7_500)
    expect(CocoScoutBalance.raw_available_cents(org)).to eq(available - 7_500)
    expect(described_class.open?(record)).to be(true)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
    expect(matched(intent)).to eq(record)
    mail = ActionMailer::Base.deliveries.find { |m| m.to.include?("owner@sg.example") && m.subject.start_with?("Disputed charge") }
    expect(mail).to be_present

    perform_enqueued_jobs { described_class.handle(dispute(intent, 6_000, "won")) }
    expect(described_class.open?(record)).to be(false)
    expect(CocoScoutBalance.raw_available_cents(org)).to eq(available - 1_500)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
    mail
  end

  it "finds a membership's charge" do
    level = org.ticket_membership_levels.create!(name: "Friend", price_cents: 6_000, status: "on_sale")
    purchase = Ticketing::Memberships.start!(level: level, email: "bella@example.com", name: "Bella Swan")
    purchase.update!(stripe_payment_intent_id: "pi_member")
    membership = purchase.ticket_memberships.first
    Ticketing::Memberships.settle!(membership, paid_at: 3.days.ago)

    mail = disputes_won_and_lost(membership.reload, "pi_member")
    expect(mail.html_part&.body&.to_s || mail.body.to_s).to include("<strong>Friend</strong> membership", "Bella Swan", "$60.00", "View the membership")
  end

  it "finds a pass's charge, as it does a \"They choose\" season's" do
    production = create(:production, organization: org)
    pass = org.ticket_passes.create!(name: "Punch Card", kind: "punch_card", price_cents: 6_000, credits: 5, ends_on: 30.days.from_now.to_date,
                                     status: "on_sale", coverages_attributes: [ { production_id: production.id } ])
    purchase = TicketPassCredits.start!(pass: pass, quantity: 1)
    purchase.ticket_pass_holdings.update_all(holder_name: "Bella Swan", holder_email: "bella@example.com")
    TicketPurchaseSettlement.settle!(purchase.reload, payment_intent_id: "pi_pass")

    mail = disputes_won_and_lost(purchase.ticket_pass_holdings.first, "pi_pass")
    expect(mail.html_part&.body&.to_s || mail.body.to_s).to include("<strong>Punch Card</strong>", "View the pass")
  end

  it "finds a course seat's charge, and counts it as the courses' money" do
    production = create(:production, organization: org, production_type: "course")
    offering = create(:course_offering, production: production, price_cents: 10_000, title: "Intro to Improv")
    registration = offering.course_registrations.create!(person: create(:person, name: "Bella Swan"), status: :confirmed, amount_cents: 10_000, tax_cents: 0,
                                                         currency: "usd", registered_at: 3.days.ago, paid_at: 3.days.ago,
                                                         stripe_payment_intent_id: "pi_course", cocoscout_fee_cents: 1_000)
    OrgCashEntry.where(source: registration).update_all(occurred_at: 3.days.ago)

    perform_enqueued_jobs { described_class.handle(dispute("pi_course", 6_000)) }
    expect(OrgCashEntry.where(source: registration, entry_type: "ticket_dispute").sum(:amount_cents)).to eq(-7_500)
    expect(CocoScoutBalance.summary(org).sources.values_at(:courses, :tickets)).to eq([ 9_000 - 7_500, 0 ])
    expect(matched("pi_course")).to eq(registration)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
  end

  it "finds the charge that paid an invoice" do
    invoice = org.invoices.new(bill_to_name: "Lincoln Park High School", issued_on: Date.current, due_on: Date.current + 15, category_key: "sponsorship")
    invoice.invoice_lines.build(description: "Program ad", quantity: 1, unit_cents: 10_000)
    invoice.save!
    InvoiceCollection.settle!(invoice, double("session", id: "cs_invoice", payment_intent: "pi_invoice", amount_total: 10_000))
    OrgCashEntry.where(organization: org).update_all(occurred_at: 3.days.ago)
    tickets = CocoScoutBalance.sources(org)[:tickets]

    mail = disputes_won_and_lost(invoice.reload, "pi_invoice")
    expect(mail.html_part&.body&.to_s || mail.body.to_s).to include("Invoice #{invoice.display_number}", "Lincoln Park High School", "View the invoice")
    expect(CocoScoutBalance.sources(org)[:tickets]).to eq(tickets)
  end

  it "finds the charge that paid a contract payment, and counts it as the contracts' money" do
    contract = create(:contract, :active, organization: org, contractor_name: "Gigi Noble Wolf", production_name: "Funhouse")
    payment = create(:contract_payment, contract: contract, direction: "incoming", amount: 100, amount_tbd: false, description: "Rent")
    ContractPaymentCollection.settle!(payment, double("session", id: "cs_contract", payment_intent: "pi_contract", amount_total: 10_000))
    OrgCashEntry.where(organization: org).update_all(occurred_at: 3.days.ago)
    before = CocoScoutBalance.sources(org).slice(:tickets, :contracts)

    mail = disputes_won_and_lost(payment.reload, "pi_contract")
    expect(mail.html_part&.body&.to_s || mail.body.to_s).to include("Funhouse", "Gigi Noble Wolf", "View the contract")
    expect(CocoScoutBalance.sources(org).slice(:tickets, :contracts)).to eq(tickets: before[:tickets], contracts: before[:contracts] - 1_500)
  end

  it "leaves a charge it can't place alone" do
    expect { described_class.handle(dispute("pi_nobody", 6_000)) }.not_to change(OrgCashEntry, :count)
  end
end
