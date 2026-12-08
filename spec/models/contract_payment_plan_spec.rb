# frozen_string_literal: true

require "rails_helper"

# A per-event deal paid ahead in a few payments on chosen dates, with the
# rehearsals paid ahead in the same payments (Tim, 2026-12-03: Abyssal Zone
# Collective pays half its charges now and half a week before it starts).
RSpec.describe "A per-event deal paid in a few payments", type: :model do
  let(:org) { create(:organization, :pro) }
  let(:location) { create(:location, organization: org) }
  let(:shows) { [ "2027-08-20 18:30", "2027-08-21 18:30", "2027-08-22 18:30" ].map { |t| Time.zone.parse(t) } }
  let(:rehearsals) { [ "2027-08-09 18:00", "2027-08-10 18:00" ].map { |t| Time.zone.parse(t) } }
  let(:halves) { [ { "percent" => 50, "due_date" => "2026-12-05" }, { "percent" => 50, "due_date" => "2027-08-02" } ] }
  let(:rehearsal_rate) do
    { "event_type" => "rehearsal", "unit" => "hourly", "amount" => 25.0, "direction" => "incoming", "settlement" => "prepaid" }
  end

  def booking(time, type)
    { "location_id" => location.id, "starts_at" => time.iso8601, "ends_at" => (time + 3.hours).iso8601, "event_type" => type }
  end

  # $300 per event, three events (one at its own $200), two three-hour
  # rehearsals at $25 an hour: $800 of events and $150 of rehearsals.
  def build_contract(parts: halves, timing: "installments", event_rates: [ rehearsal_rate ])
    create(:contract, organization: org, contractor_name: "Abyssal Zone Collective",
                      contract_start_date: rehearsals.first.to_date, contract_end_date: shows.last.to_date,
                      draft_data: {
                        "bookings" => rehearsals.map { |t| booking(t, "rehearsal") } + shows.map { |t| booking(t, "show") },
                        # What the form's own preview sent; the plan's amounts are worked out again here.
                        "payments" => [ { "description" => "Payment 1 of 2", "source" => "Per event", "amount" => 450, "direction" => "incoming", "due_date" => "2026-12-05", "plan_part" => 1 },
                                        { "description" => "Payment 2 of 2", "source" => "Per event", "amount" => 450, "direction" => "incoming", "due_date" => "2027-08-02", "plan_part" => 2 } ],
                        "payment_structure" => "per_event",
                        "payment_config" => { "settlement_basis" => "flat", "per_event_amount" => "300", "per_event_direction" => "incoming",
                                              "per_event_timing" => timing, "per_event_installments" => parts,
                                              "event_rates" => event_rates,
                                              "date_terms" => { shows.last.iso8601 => { "amount" => 200.0 } } }
                      })
  end

  def plan_rows(contract)
    contract.contract_payments.reload.select(&:plan_part?).sort_by(&:plan_part)
  end

  describe "the parts as saved" do
    it "puts them in date order and gives the last whatever is left" do
      parts = Contract.normalize_plan_parts([ { "percent" => "40", "due_date" => "2027-08-02" },
                                              { "percent" => "25", "due_date" => "2026-12-05" },
                                              { "percent" => "10", "due_date" => "" } ])

      expect(parts).to eq([ { "percent" => 25.0, "due_date" => "2026-12-05" }, { "percent" => 75.0, "due_date" => "2027-08-02" } ])
    end
  end

  describe "before it's signed" do
    it "splits every date's fee and the paid-ahead rehearsals across the payments" do
      contract = build_contract

      expect(contract.billed_draft_payments.map { |p| p.slice("description", "amount", "due_date", "direction") }).to eq([
        { "description" => "Payment 1 of 2", "amount" => 475.0, "due_date" => "2026-12-05", "direction" => "incoming" },
        { "description" => "Payment 2 of 2", "amount" => 475.0, "due_date" => "2027-08-02", "direction" => "incoming" }
      ])
      expect(contract.billed_draft_payments.first["notes"]).to eq("50% of the $950.00 for 3 events and 2 rehearsals.")
      # The rehearsals are in those payments, so none is charged on its own date.
      expect(contract.draft_event_rate_charges).to be_empty
      expect(contract.draft_prepaid_sentences).to eq([ "Rehearsal charges ($150.00 in all) are paid ahead, in the payments below." ])
      expect(contract.deal_summary.find { |l| l[:label] == "Paid" }[:value]).to eq("In 2 payments: 50% by Dec 5, 2026 and 50% by Aug 2, 2027")
    end

    it "says each date is paid for in the payments, except one priced at $0" do
      contract = build_contract
      terms = contract.draft_date_terms.merge(rehearsals.first.iso8601 => { "total" => 0.0 })
      contract.update!(draft_data: contract.draft_data.merge("payment_config" => contract.draft_payment_config.merge("date_terms" => terms)))

      nights = ContractDraftDatesAndMoney.new(contract).rows.select { |row| row.kind == :night }
      expect(nights.map { |row| row.lines.map(&:text) }).to eq([
        [ "Nothing is due on this date." ], # the rehearsal priced at $0
        *Array.new(4) { [ "Paid for in the contract's payments, not on this date." ] }
      ])
    end

    it "gives the last payment the cents the others leave" do
      thirds = [ { "percent" => 33, "due_date" => "2026-12-05" }, { "percent" => 33, "due_date" => "2027-01-05" }, { "percent" => 34, "due_date" => "2027-08-02" } ]
      contract = build_contract(parts: thirds, event_rates: [ rehearsal_rate.merge("amount" => 25.01) ])

      amounts = contract.billed_draft_payments.map { |p| p["amount"] }
      expect(amounts.sum.round(2)).to eq(950.06)
      expect(amounts).to eq([ 313.52, 313.52, 323.02 ])
    end

    it "keeps a payment added by hand beside the plan's" do
      contract = build_contract
      extra = { "description" => "Damage deposit", "amount" => 100, "direction" => "incoming", "due_date" => "2027-08-01", "extra" => true }
      contract.update!(draft_data: contract.draft_data.merge("payments" => contract.draft_payments + [ extra ]))

      expect(contract.billed_draft_payments.map { |p| p["description"] }).to eq([ "Payment 1 of 2", "Payment 2 of 2", "Damage deposit" ])
    end

    it "bills each rehearsal on its own date when the events are paid event by event" do
      contract = build_contract(timing: "per_event")

      expect(contract.draft_prepaid_charges).to be_empty
      expect(contract.draft_event_rate_charges.map { |c| [ c["amount"], c["settlement"] ] }).to eq([ [ 75.0, "direct" ], [ 75.0, "direct" ] ])
    end
  end

  describe "once it's signed" do
    it "makes the plan's payments and nothing for each date" do
      contract = build_contract
      expect(contract.activate!).to be(true)

      expect(contract.contract_payments.reload.map { |p| [ p.description, p.amount.to_f, p.due_date.to_s, p.direction, p.show_id ] }).to contain_exactly(
        [ "Payment 1 of 2", 475.0, "2026-12-05", "incoming", nil ],
        [ "Payment 2 of 2", 475.0, "2027-08-02", "incoming", nil ]
      )
      nights = ContractDatesAndMoney.new(contract).rows.select { |row| row.kind == :night }
      expect(nights.flat_map { |row| row.lines.map(&:text) }.uniq).to eq([ "Paid for in the contract's payments, not on this date." ])
      expect(plan_rows(contract).map(&:plan_part)).to eq([ 1, 2 ])
      expect(plan_rows(contract)).to all(be_collectable_online)
      expect(plan_rows(contract).map(&:combinable?)).to eq([ false, false ])
    end

    it "leaves a paid payment as it was paid and puts a removed date's fee on the one still owed" do
      contract = build_contract
      contract.activate!
      plan_rows(contract).first.mark_paid!(method: "check")

      rental = contract.space_rentals.find_by(starts_at: shows.first)
      ContractDateChanges.remove!(contract: contract, rental: rental)

      # $950 less the $300 date is $650; $475 of it is paid.
      expect(plan_rows(contract).map { |p| [ p.amount.to_f, p.status ] }).to eq([ [ 475.0, "paid" ], [ 175.0, "pending" ] ])
    end

    it "adds a date an amendment brings to what's still owed, and stages nothing twice" do
      contract = build_contract
      contract.activate!
      plan_rows(contract).first.mark_paid!(method: "check")

      added = Time.zone.parse("2027-08-27 18:30")
      contract.apply_amendment!({
        "new_bookings" => [ { "location_id" => location.id, "starts_at" => added.iso8601, "duration" => "3", "event_type" => "show" } ],
        "payments" => contract.draft_payments
      })

      expect(contract.contract_payments.reload.map { |p| [ p.description, p.amount.to_f, p.status ] }).to contain_exactly(
        [ "Payment 1 of 2", 475.0, "paid" ],
        [ "Payment 2 of 2", 775.0, "pending" ] # $1,250 in all now
      )
    end

    it "makes a Balance payment for a date added after every payment was paid" do
      contract = build_contract
      contract.activate!
      plan_rows(contract).each { |p| p.mark_paid!(method: "check") }

      added = Time.zone.parse("2027-08-27 18:30")
      contract.apply_amendment!({ "new_bookings" => [ { "location_id" => location.id, "starts_at" => added.iso8601, "duration" => "3", "event_type" => "show" } ] })

      balance = plan_rows(contract).last
      expect([ balance.description, balance.amount.to_f, balance.status ]).to eq([ "Balance", 300.0, "pending" ])

      # Settling again changes nothing.
      expect { contract.settle_payment_plan! }.not_to(change { contract.contract_payments.reload.map { |p| [ p.id, p.amount.to_f ] } })
    end

    it "follows the deal when the payments' dates and shares change" do
      contract = build_contract
      contract.activate!

      thirds = [ { "percent" => 20.0, "due_date" => "2026-12-05" }, { "percent" => 30.0, "due_date" => "2027-03-01" }, { "percent" => 50.0, "due_date" => "2027-08-02" } ]
      contract.apply_amendment!({ "payment_config" => contract.draft_payment_config.merge("per_event_installments" => thirds) })

      expect(plan_rows(contract).map { |p| [ p.description, p.amount.to_f, p.due_date.to_s ] }).to eq([
        [ "Payment 1 of 3", 190.0, "2026-12-05" ], [ "Payment 2 of 3", 285.0, "2027-03-01" ], [ "Payment 3 of 3", 475.0, "2027-08-02" ]
      ])
    end

    it "says the change in the amendment's summary" do
      contract = build_contract(timing: "per_event")
      contract.activate!

      config = contract.draft_payment_config.merge("per_event_timing" => "installments")
      lines = ContractAmendmentSummary.lines(contract, { "payment_config" => config })

      expect(lines).to include("The events are paid in 2 payments: 50% by Dec 5, 2026 and 50% by Aug 2, 2027, with the rehearsals paid ahead in them.")
    end

    it "takes a canceled date out of what's still owed" do
      contract = build_contract
      contract.activate!

      contract.contract_shows.find_by(date_and_time: shows.first).update!(canceled: true)

      expect(plan_rows(contract).map { |p| p.amount.to_f }).to eq([ 325.0, 325.0 ])
    end

    it "turns a deal paid event by event into one paid in a few payments" do
      contract = build_contract(timing: "per_event", event_rates: [ rehearsal_rate.merge("settlement" => "direct") ])
      contract.update!(draft_data: contract.draft_data.merge("payments" => shows.map { |t|
        { "description" => "#{t.strftime('%b %-d')} event", "source" => "Per event", "amount" => 300, "direction" => "incoming", "due_date" => t.to_date.iso8601, "event_date" => t.iso8601 }
      }))
      contract.activate!
      expect(contract.contract_payments.count).to eq(5) # three events, two rehearsals

      config = contract.draft_payment_config.merge("per_event_timing" => "installments", "event_rates" => [ rehearsal_rate ])
      contract.apply_amendment!({ "payment_config" => config, "payments" => build_contract.draft_payments })

      expect(contract.contract_payments.reload.map { |p| [ p.description, p.amount.to_f ] }).to contain_exactly(
        [ "Payment 1 of 2", 475.0 ], [ "Payment 2 of 2", 475.0 ]
      )
    end
  end
end
