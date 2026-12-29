# frozen_string_literal: true

require "rails_helper"

# An account that disagrees with its records is restated from them, and the
# Checks page says what was corrected.
RSpec.describe BooksHeal do
  let(:org) { create(:organization, :pro, stripe_account_id: "acct_sg", payouts_enabled: true) }
  let(:payee) { create(:person) }

  def balance(key)
    ChartOfAccounts.account(org, key).natural_balance_cents
  end

  it "restates what is owed to a payee whose ledger row changed behind the books" do
    row = PayoutLedgerEntry.post!(organization: org, payee: payee, entry_type: "earning", amount_cents: 14_506, description: "Staff pay: Tips")
    PayoutLedgerEntry.where(id: row.id).update_all(amount_cents: 3_998)
    expect(BooksReconciliation.check(org).map(&:account)).to eq([ "owed_to_payees" ])

    expect(BooksReconciliation.record!(org)).to eq([])
    expect(balance(:owed_to_payees)).to eq(3_998)
    expect(LedgerPosting.trial_balance(org).values.sum).to eq(0)
    correction = BooksReconciliation.corrections(org).first
    expect([ correction.account, correction.books_cents, correction.expected_cents, correction.on ]).to eq([ "owed_to_payees", 14_506, 3_998, Date.current ])
  end

  it "takes back an entry whose ledger row is gone" do
    row = PayoutLedgerEntry.post!(organization: org, payee: payee, entry_type: "earning", amount_cents: 5_000, description: "Show pay")
    PayoutLedgerEntry.where(id: row.id).delete_all

    expect(BooksReconciliation.record!(org)).to eq([])
    expect(balance(:owed_to_payees)).to eq(0)
  end

  it "posts the row as it stands when it is saved twice in one transaction" do
    source = PayoutBatch.create!(organization: org, status: "draft")
    PayoutLedgerEntry.transaction do
      PayoutLedgerEntry.post!(organization: org, payee: payee, entry_type: "earning", amount_cents: 14_506, source: source)
      PayoutLedgerEntry.post!(organization: org, payee: payee, entry_type: "earning", amount_cents: 3_998, source: source)
    end

    expect(balance(:owed_to_payees)).to eq(3_998)
    expect(BooksReconciliation.check(org)).to eq([])
  end

  it "leaves a ticket order's disagreement for a person to read" do
    listing = create(:ticket_listing, organization: org)
    tier = listing.ticket_tiers.create!(name: "General", price_cents: 2_000)
    order = TicketCheckout.start!(listing: listing, quantities: { tier.id.to_s => "1" })
    TicketOrderSettlement.settle!(order, payment_intent_id: "pi_heal")
    LedgerPosting.unpost!(source: order.reload, kind: "sale")

    expect(BooksReconciliation.record!(org).map(&:account)).to include("cocoscout_balance")
    expect(BooksReconciliation.corrections(org)).to eq([])
  end

  it "leaves a course's money out of Financials against Books" do
    production = create(:production, organization: org, production_type: "course")
    offering = create(:course_offering, production: production, price_cents: 3_900)
    offering.course_registrations.create!(
      person: create(:person), status: :confirmed, amount_cents: 3_900, tax_cents: 400, currency: "usd",
      registered_at: Time.current, paid_at: Time.current, stripe_checkout_session_id: "cs_h", stripe_payment_intent_id: "pi_h",
      cocoscout_fee_cents: 0
    )
    expect(balance(:course_income)).to eq(3_900)
    expect(BooksReconciliation.financials_vs_books(org, period_key: "this_month")).to eq([])
  end

  describe "a settled day whose register changed afterward" do
    let(:lodge) { create(:location, organization: org, name: "The Lodge") }
    let(:integration) do
      org.integrations.create!(provider: "square", tokens: { "access_token" => "tok", "expires_at" => 30.days.from_now.iso8601 }, status: "connected",
                               settings: { "locations" => [ { "id" => "L1", "name" => "The bar" } ], "location_map" => { "L1" => lodge.id.to_s },
                                           "category_map" => { "C_BEER" => "bar" } })
    end
    let(:date) { Date.new(2026, 12, 10) }
    let!(:register) do
      integration.register_days.create!(organization: org, location: lodge, external_location_id: "L1", business_date: date,
                                        sales_by_category: { "bar" => 1_900 }, gross_cents: 1_900, tax_cents: 195, net_cents: 2_095, orders_count: 2, pulled_at: Time.current)
    end
    let!(:settled) { SettlementDay.create!(organization: org, date: date, status: "settled").tap { |record| SettlementPoster.post!(record) } }

    it "is posted again from the register as it is now" do
      expect(balance(:tax_to_remit)).to eq(195)
      register.update!(sales_by_category: { "bar" => 3_628 }, gross_cents: 3_628, tax_cents: 372, net_cents: 4_000, orders_count: 3)
      expect(BooksReconciliation.check(org).map(&:account)).to eq([ "tax_to_remit" ])

      expect(BooksReconciliation.record!(org)).to eq([])
      expect(balance(:tax_to_remit)).to eq(372)
      expect(balance(:bar_income)).to eq(3_628)
    end

    it "is posted again when the register sync brings a late sale" do
      api = instance_double(SquareApi)
      allow(SquareApi).to receive(:new).and_return(api)
      allow(api).to receive(:catalog).and_return([
        { "type" => "ITEM", "id" => "I_BEER", "item_data" => { "name" => "Beer", "reporting_category" => { "id" => "C_BEER" }, "variations" => [ { "id" => "V_BEER" } ] } },
        { "type" => "CATEGORY", "id" => "C_BEER", "category_data" => { "name" => "Beer" } }
      ])
      allow(api).to receive(:locations).and_return([ { "id" => "L1", "name" => "The bar" } ])
      allow(api).to receive(:merchant).and_return({ "business_name" => "The Lodge LLC" })
      allow(api).to receive(:payments).and_return([])
      allow(api).to receive(:orders).and_return([
        { "closed_at" => Time.zone.local(2026, 12, 10, 21, 10).iso8601, "total_tax_money" => { "amount" => 372 },
          "line_items" => [ { "catalog_object_id" => "V_BEER", "gross_sales_money" => { "amount" => 3_628 } } ] }
      ])

      SquareSync.pull!(integration, from: date, to: date, trigger: "morning")
      expect(register.reload.tax_cents).to eq(372)
      expect(balance(:tax_to_remit)).to eq(372)
      expect(BooksReconciliation.check(org)).to eq([])
    end
  end
end
