# frozen_string_literal: true

require "rails_helper"

# Tim, 2026-12-20: on Profit, this month's tile is "a projection of what we
# anticipate the profit to be".
RSpec.describe MonthEndProfit do
  let(:org) { create(:organization) }

  def ticket(id, show_on:, sold_at:, cents:)
    CocoScoutLedgerEntry.create!(entry_type: "ticket_fee", amount_cents: cents, occurred_at: sold_at, applies_on: show_on,
                                 source_type: "TicketOrder", source_id: id, organization: org)
  end

  it "adds what the month is still owed to its profit so far, each line from last month" do
    travel_to Time.zone.local(2026, 12, 20, 10) do
      # November's show sold half its tickets a week or more ahead
      ticket(1, show_on: Date.new(2026, 11, 20), sold_at: Time.zone.local(2026, 11, 10), cents: 1_000)
      ticket(2, show_on: Date.new(2026, 11, 20), sold_at: Time.zone.local(2026, 11, 19), cents: 1_000)
      # December 27's show has sold $10 a week out, so it should sell $10 more
      ticket(3, show_on: Date.new(2026, 12, 27), sold_at: Time.zone.local(2026, 12, 15), cents: 1_000)
      # November's usage bill, and none for December yet
      BillingInvoice.create!(organization: org, stripe_invoice_id: "in_nov", kind: "usage", status: "paid", amount_due_cents: 15_900,
                             amount_paid_cents: 15_900, period_start: Time.zone.local(2026, 11, 1), period_end: Time.zone.local(2026, 12, 1))
      # Amazon billed November and not December yet; Mailgun billed both
      CompanyExpense.create!(vendor: "Amazon", category: "hosting", bill_total_cents: 13_500, period_month: Date.new(2026, 11, 1), confirmed_at: Time.current)
      CompanyExpense.create!(vendor: "Mailgun", category: "software", bill_total_cents: 1_000, period_month: Date.new(2026, 11, 1), confirmed_at: Time.current)
      CompanyExpense.create!(vendor: "Mailgun", category: "software", bill_total_cents: 1_700, period_month: Date.new(2026, 12, 1), confirmed_at: Time.current)
      allow_any_instance_of(StripeFeesToCome).to receive(:this_month_cents).and_return(5_000)

      finances = CocoScoutFinances.new("this_month", give_back: [])
      month_end = described_class.new(finances)
      expect(month_end.so_far_cents).to eq(1_000 - 1_700)
      expect(month_end.lines).to eq([
        [ "Tickets still to sell", 1_000 ],
        [ "Usage bills to come", 15_900 ],
        [ "Stripe's fees to come", -5_000 ],
        [ "Amazon", -13_500 ]
      ])
      expect(month_end.cents).to eq(-700 + 1_000 + 15_900 - 5_000 - 13_500)
    end
  end
end
