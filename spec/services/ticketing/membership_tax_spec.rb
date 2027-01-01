# frozen_string_literal: true

require "rails_helper"

# Sales tax on a membership (the 1.7 plan's §7): none until the
# organization enables it, then its ticket tax or a tax of its own. The
# tax is on the membership, on the Sales tax page as a line of its own,
# set aside with the ticket tax, and in Books.
RSpec.describe Ticketing::MembershipTax do
  let(:org) { create(:organization, :pro) }
  let(:profile) { TicketingProfile.for(org) }
  let(:level) { org.ticket_membership_levels.create!(name: "Garter Club", price_cents: 12_000, status: "on_sale") }

  before do
    profile.update!(enabled: true, default_fee_mode: "buyer")
    allow(Stripe::Refund).to receive(:create).and_return(double(id: "re_all"))
  end

  def start = Ticketing::Memberships.start!(level: level, email: "maya.ellis@example.com", name: "Maya Ellis")

  def paid(at: 3.days.ago)
    purchase = start
    purchase.update!(stripe_payment_intent_id: "pi_member")
    membership = purchase.ticket_memberships.first
    Ticketing::Memberships.settle!(membership, paid_at: at)
    membership.reload
  end

  def balance(key) = ChartOfAccounts.account(org, key).natural_balance_cents

  it "carries no tax until the organization enables it" do
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    purchase = start
    membership = purchase.ticket_memberships.first
    expect([ membership.tax_cents, membership.tax_lines, purchase.tax_cents ]).to eq([ 0, [], 0 ])
    Ticketing::Memberships.settle!(membership, paid_at: Time.current)
    expect(TaxLine.where(taxable: membership)).to be_empty
    expect(balance(:tax_to_remit)).to eq(0)
  end

  it "uses the ticket tax, added on top: 10.25% of $120 is $12.30" do
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    profile.update!(membership_tax: "tickets")
    purchase = start
    membership = purchase.ticket_memberships.first
    expect([ membership.tax_cents, membership.added_tax_cents, purchase.tax_cents ]).to eq([ 1_230, 1_230, 1_230 ])
    expect(membership.tax_lines.first).to include("name" => "Sales tax", "rate_bps" => 1_025, "included" => false, "base_cents" => 12_000)
    expect(membership.total_cents).to eq(12_000 + 1_230 + membership.buyer_fee_cents)
    expect(described_class.label(membership.tax_lines)).to eq("Sales tax 10.25%")
  end

  it "uses a tax of its own, by its name on receipts" do
    profile.update!(membership_tax: "own", membership_tax_name: "Amusement tax", membership_tax_percent: 9)
    membership = start.ticket_memberships.first
    expect(membership.tax_cents).to eq(1_080)
    expect(membership.tax_lines.first).to include("name" => "Amusement tax", "rate_bps" => 900, "tax_rate_id" => nil)
  end

  it "holds the tax inside the price when the ticket tax is included" do
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "included")
    profile.update!(membership_tax: "tickets")
    membership = paid
    expect([ membership.tax_cents, membership.added_tax_cents, membership.included_tax_cents ]).to eq([ 1_116, 0, 1_116 ])
    expect(membership.total_cents).to eq(12_000 + membership.buyer_fee_cents)
    expect([ balance(:membership_dues), balance(:tax_to_remit) ]).to eq([ 12_000 - 1_116, 1_116 ])
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
  end

  it "records the tax when it's paid: in Books, on the Sales tax page as a line of its own, and set aside" do
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    profile.update!(membership_tax: "tickets")
    org.update!(sales_tax_set_aside_since: 1.year.ago.to_date)
    membership = paid

    line = TaxLine.find_by!(taxable: membership)
    expect(line).to have_attributes(name: "Sales tax", rate_bps: 1_025, base_cents: 12_000, tax_cents: 1_230, included: false, sale_date: membership.paid_at.to_date)
    expect([ balance(:membership_dues), balance(:tax_to_remit) ]).to eq([ 12_000, 1_230 ])
    expect(balance(:cocoscout_balance)).to eq(OrgCashEntry.where(organization: org).sum(:amount_cents))
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
    expect(BooksReconciliation.check(org).map(&:account)).not_to include("tax_to_remit")

    expect(SalesTaxSetAside.cents(org)).to eq(1_230)

    returns = SalesTaxReturns.new(org)
    the_return = returns.all.find { |r| r.period.cover?(membership.paid_at.to_date) }
    expect(the_return.lines.map { |l| [ l.kind, l.label, l.sales_cents, l.to_pay_cents ] }).to eq([ [ :memberships, "Sales tax 10.25% on memberships", 12_000, 1_230 ] ])
    expect(returns.taxes.first.collected_on).to include("memberships")

    report = TicketTaxReport.new(org, from: 1.month.ago.to_date, to: Date.current)
    expect(report.total_net_cents).to eq(1_230)
    expect(TicketTaxReport.new(org, from: 1.month.ago.to_date, to: Date.current, kind: "courses").total_net_cents).to eq(0)
  end

  it "gives the tax back with a refund, in proportion" do
    TicketTaxSetting.save!(org, name: "Sales tax", percent: "10.25", mode: "added")
    profile.update!(membership_tax: "tickets")
    membership = paid
    Ticketing::MembershipRefunds.refund!(membership, amount_cents: membership.total_cents)

    expect(TaxLine.where(taxable: membership).sum(:tax_cents)).to eq(0)
    expect(TaxLine.where(taxable: membership).where.not(reversal_of_id: nil).pick(:tax_cents)).to eq(-1_230)
    expect([ balance(:membership_dues), balance(:tax_to_remit), balance(:fees_paid_by_buyers) ]).to eq([ 0, 0, 0 ])
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
  end
end
