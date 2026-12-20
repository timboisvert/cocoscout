# frozen_string_literal: true

require "rails_helper"

# Tim, 2026-12-20: "for this month it should include the expected ones as
# well ... You know what we have to pay people. You know what people are
# gonna pay us."
RSpec.describe MonthEndProfit do
  let(:org) { create(:organization, name: "Stars & Garters", pro_monthly_from: Time.zone.local(2026, 10, 1)) }

  def ticket(id, show_on:, sold_at:, cents:)
    CocoScoutLedgerEntry.create!(entry_type: "ticket_fee", amount_cents: cents, occurred_at: sold_at, applies_on: show_on,
                                 source_type: "TicketOrder", source_id: id, organization: org)
  end

  def paid(count, model, month)
    count.times { model.create!(organization: org, person: create(:person), billing_month: month) }
  end

  it "puts what this month is still owed in its own streams, marked expected, and the profit it will likely end at" do
    travel_to Time.zone.local(2026, 12, 20, 10) do
      # November's show sold half its tickets a week or more ahead
      ticket(1, show_on: Date.new(2026, 11, 20), sold_at: Time.zone.local(2026, 11, 10), cents: 1_000)
      ticket(2, show_on: Date.new(2026, 11, 20), sold_at: Time.zone.local(2026, 11, 19), cents: 1_000)
      # December 27's show has sold $10 a week out, so it should sell $10 more
      ticket(3, show_on: Date.new(2026, 12, 27), sold_at: Time.zone.local(2026, 12, 15), cents: 1_000)
      # Paid through CocoScout: 2 staff and 5 others in November; 1 and 6 so far in December
      paid(2, StaffActivation, Date.new(2026, 11, 1))
      paid(5, PerformerActivation, Date.new(2026, 11, 1))
      paid(1, StaffActivation, Date.new(2026, 12, 1))
      paid(6, PerformerActivation, Date.new(2026, 12, 1))
      # Amazon billed November and not December yet; Mailgun billed both
      CompanyExpense.create!(vendor: "Amazon", category: "hosting", bill_total_cents: 13_500, period_month: Date.new(2026, 11, 1), confirmed_at: Time.current)
      CompanyExpense.create!(vendor: "Mailgun", category: "software", bill_total_cents: 1_000, period_month: Date.new(2026, 11, 1), confirmed_at: Time.current)
      CompanyExpense.create!(vendor: "Mailgun", category: "software", bill_total_cents: 1_700, period_month: Date.new(2026, 12, 1), confirmed_at: Time.current)
      allow_any_instance_of(StripeFeesToCome).to receive(:this_month_cents).and_return(5_000)

      finances = CocoScoutFinances.new("this_month", give_back: [], expected: true)
      month_end = finances.expected
      # December's bill: Pro, and at least November's people (2 staff, 6 others)
      expect(month_end.bills.map { |bill| [ bill.organization, bill.pro_cents, bill.staff, bill.others ] }).to eq([ [ org, 2_900, 2, 6 ] ])
      expect(month_end.lines).to eq([
        [ "Tickets still to sell", 1_000 ],
        [ "Pro on bills still to be sent", 2_900 ],
        [ "Usage on bills still to be sent", 2 * 500 + 6 * 300 ],
        [ "Stripe's fees still to come", -5_000 ],
        [ "Amazon", -13_500 ]
      ])
      expect(month_end.basis).to include("Stars & Garters: 2 staff and 6 others")

      # Each in its stream, so the tiles are what the month will likely end at
      lines = finances.streams.flat_map { |stream| stream[:lines] }.to_h
      expect(lines).to include("Pro on this month's bills, still to be sent, expected" => 2_900, "Stripe's fees still to come this month, expected" => -5_000)
      expect(finances.fixed_costs.flat_map { |part| part[:lines] }).to include([ "Amazon (hosting), expected", 13_500 ])
      expect(finances.counted_net_cents).to eq(1_000 - 1_700)
      expect(finances.net_cents).to eq(-700 + 1_000 + 2_900 + 2_800 - 5_000 - 13_500)

      # A month that's over is what was counted, nothing more
      expect(CocoScoutFinances.new("last_month", give_back: [], expected: true).expected).to be_nil
      # Once December's bill is sent, it's counted, not expected
      BillingInvoice.create!(organization: org, stripe_invoice_id: "in_dec", kind: "usage", status: "open", amount_due_cents: 5_700, amount_remaining_cents: 5_700,
                             period_start: Time.zone.local(2026, 12, 1), period_end: Time.zone.local(2027, 1, 1))
      expect(described_class.new.bills).to be_empty
    end
  end
end
