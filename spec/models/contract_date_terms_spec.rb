# frozen_string_literal: true

require "rails_helper"

# Each date's own terms (Review the dates, 2026-10-16): the deal sets what
# every date gets, one date can differ, down to $0, and billing and settlement
# follow the date once it's a show.
RSpec.describe "Contract date terms", type: :model do
  let(:org) { create(:organization, :pro) }
  let(:location) { create(:location, organization: org) }
  let(:show_times) { [ Time.zone.parse("2026-10-10 19:00"), Time.zone.parse("2026-10-17 19:00") ] }
  let(:rehearsal_times) { [ Time.zone.parse("2026-10-07 18:00"), Time.zone.parse("2026-10-14 18:00") ] }
  let(:rehearsal_rate) do
    { "event_type" => "rehearsal", "unit" => "per_event", "amount" => 50.0, "direction" => "incoming", "settlement" => "direct" }
  end

  def booking(time, type)
    { "location_id" => location.id, "starts_at" => time.iso8601, "ends_at" => (time + 3.hours).iso8601, "event_type" => type }
  end

  def revenue_share_contract
    create(:contract, organization: org, contractor_name: "Improvised Animorphs",
                      contract_start_date: rehearsal_times.first.to_date, contract_end_date: show_times.last.to_date,
                      draft_data: {
                        "bookings" => show_times.map { |t| booking(t, "show") } + rehearsal_times.map { |t| booking(t, "rehearsal") },
                        "payments" => [ { "description" => "October revenue share", "amount" => 0, "amount_tbd" => true,
                                          "direction" => "outgoing", "due_date" => "2026-10-31" } ],
                        "payment_structure" => "revenue_share",
                        "payment_config" => { "who_sells_tickets" => "org", "settlement_basis" => "revenue_share",
                                              "revenue_our_share" => 30, "revenue_settlement" => "monthly",
                                              "event_rates" => [ rehearsal_rate ] }
                      })
  end

  it "knows what each kind of date can change, and what the deal gives it" do
    contract = revenue_share_contract
    expect([ contract.date_term_field("rehearsal"), contract.usual_date_term("rehearsal") ]).to eq([ :amount, 50.0 ])
    expect([ contract.date_term_field("show"), contract.usual_date_term("show") ]).to eq([ :share, 30.0 ])
    expect(contract.date_terms_words("show", {})).to eq([ "Revenue share", "30% of ticket sales to us", false ])
    expect(contract.date_terms_words("rehearsal", { "amount" => 0.0 })).to eq([ "$0 this rehearsal", "Usually $50 per rehearsal", true ])
  end

  it "bills an hourly date its one price for the whole date" do
    rehearsal_rate.merge!("unit" => "hourly", "amount" => 30.0)
    contract = revenue_share_contract
    marked_down, usual = rehearsal_times.map(&:iso8601)
    contract.set_draft_date_terms!([ marked_down ], value: "10", note: nil, field: :amount, whole: true)
    contract.activate!

    fees = contract.contract_payments.where("description LIKE 'Rehearsal — %'").order(:due_date)
    expect(fees.map { |fee| fee.amount.to_f }).to eq([ 10.0, 90.0 ])
  end

  it "prices a rehearsal on the signed document at its own rate, never the deal's per-event rent" do
    rehearsal_rate.merge!("unit" => "hourly", "amount" => 30.0)
    times = rehearsal_times.map(&:iso8601)
    contract = create(:contract, organization: org, contractor_name: "Live Variety",
                                 contract_start_date: rehearsal_times.first.to_date, contract_end_date: show_times.last.to_date,
                                 draft_data: {
                                   "bookings" => show_times.map { |t| booking(t, "show") } + rehearsal_times.map { |t| booking(t, "rehearsal") },
                                   "payments" => show_times.map { |t| { "description" => "Event", "amount" => 300, "source" => "Per event",
                                                                        "direction" => "incoming", "due_date" => t.to_date.iso8601,
                                                                        "event_date" => t.iso8601 } },
                                   "payment_structure" => "per_event",
                                   "payment_config" => { "per_event_amount" => "300", "per_event_timing" => "per_event",
                                                         "event_rates" => [ rehearsal_rate ] }
                                 })
    # Three hours, two included: the date's own hourly rate makes it $30.
    contract.set_draft_date_terms!([ times.first ], value: "10", note: nil, field: :amount)

    rent = contract.send(:license_schedule_rows).to_h { |row| [ row[:date], row[:rent] ] }
    expect(rent.values_at(*rehearsal_times.map { |t| t.strftime("%a %b %-d, %Y") })).to eq([ "$30.00", "$90.00" ])
    expect(rent.values_at(*show_times.map { |t| t.strftime("%a %b %-d, %Y") })).to eq([ "$300.00", "$300.00" ])
  end

  it "keeps a date's own terms, drops ones back to the deal, and stamps them on the shows" do
    contract = revenue_share_contract
    free, paid = rehearsal_times.map(&:iso8601)
    contract.set_draft_date_terms!([ free ], value: "0", note: "Tech rehearsal, included", field: :amount)
    contract.set_draft_date_terms!([ paid ], value: "50", note: "", field: :amount) # the deal's own rate: nothing kept
    contract.set_draft_date_terms!([ show_times.first.iso8601 ], value: "0", note: nil, field: :share)
    contract.set_draft_date_terms!([ show_times.first.iso8601 ], value: "", note: nil, field: :amount) # wrong kind: ignored

    expect(contract.reload.draft_date_terms).to eq(
      free => { "amount" => 0.0, "note" => "Tech rehearsal, included" },
      show_times.first.iso8601 => { "share" => 0.0 }
    )

    # Financials saves again: the dates keep their terms.
    contract.update_draft_step(:payment_config, contract.draft_payment_config.merge("revenue_our_share" => 30))
    contract.activate!

    fees = contract.contract_payments.where("description LIKE 'Rehearsal — %'").order(:due_date)
    expect(fees.map { |p| [ p.description, p.amount.to_f ] }).to eq([ [ "Rehearsal — Oct 14, 2026", 50.0 ] ]) # Oct 7 is $0
    rehearsal = contract.contract_shows.find_by(date_and_time: rehearsal_times.first)
    expect(rehearsal.contract_terms).to eq("amount" => 0.0, "note" => "Tech rehearsal, included")

    # Settlement, show by show: the first show is 0% to us, so they keep it all.
    first, second = show_times.map { |t| contract.contract_shows.find_by(date_and_time: t) }
    [ first, second ].each { |show| create(:show_financials, show: show, ticket_revenue: 1_000) }
    [ first, second ].each(&:reload)
    expect(first.show_financials.total_revenue).to eq(1_000)
    expect(contract.our_share_for(first)).to eq(0.0)
    expect(contract.settled_share_amount([ first, second ])).to eq(1_700.0) # theirs: 100% + 70%
  end

  it "says a night's own share on its night-by-night settlement" do
    contract = create(:contract, organization: org, draft_data: {
      "bookings" => show_times.map { |t| booking(t, "show") },
      "payment_structure" => "revenue_share",
      "payment_config" => { "who_sells_tickets" => "org", "settlement_basis" => "revenue_share", "revenue_our_share" => 30, "revenue_settlement" => "same_day" },
      "payments" => show_times.map { |t| { "description" => "#{t.strftime('%b %-d')} — 70% to them", "amount" => 0, "amount_tbd" => true, "direction" => "outgoing",
                                           "source" => "Revenue share", "due_date" => t.to_date.to_s } }
    })
    contract.set_draft_date_terms!([ show_times.first.iso8601 ], value: "0", note: nil, field: :share)
    expect(contract.reload.billed_draft_payments.map { |p| p["description"] }).to eq([ "Oct 10 — 100% to them", "Oct 17 — 70% to them" ])
  end

  it "prices a per-show fee by each show's own" do
    contract = create(:contract, :active, organization: org, draft_data: {
      "payment_structure" => "flat_fee",
      "payment_config" => { "settlement_basis" => "revenue_minus_fee", "flat_fee_direction" => "ticket_revenue_minus_fee",
                            "flat_fee_amount" => 300, "flat_fee_basis" => "per_show" }
    })
    expect(contract.date_term_field("show")).to eq(:amount)
    shows = [ build(:show, contract_terms: { "amount" => 0.0 }), build(:show) ]
    expect(contract.flat_fee_for_shows(shows)).to eq(300.0)
    expect(contract.flat_fee_for_shows(2)).to eq(600.0)
  end

  # Tim, 2026-12-29: two New Year's Eve acts' $100 pointed at no show.
  it "points a flat fee per show's payments at their shows, and leaves a deposit alone" do
    deposit_on = show_times.first.to_date - 14
    contract = create(:contract, organization: org, contractor_name: "What a Year", draft_data: {
      "bookings" => show_times.map { |t| booking(t, "show") },
      "payment_structure" => "flat_fee",
      "payment_config" => { "settlement_basis" => "flat", "flat_fee_amount" => "100", "flat_fee_basis" => "per_show" },
      "payments" => [ { "description" => "Deposit", "amount" => 50, "direction" => "outgoing", "due_date" => deposit_on.to_s } ] +
                    show_times.map { |t| { "description" => "Contract payment", "amount" => 100, "direction" => "outgoing", "source" => "Flat fee", "due_date" => t.to_date.to_s } }
    })
    contract.activate!

    shows = contract.reload.contract_shows.order(:date_and_time).to_a
    fees = contract.contract_payments.where(description: "Contract payment").order(:due_date).to_a
    expect(fees.map(&:show_id)).to eq(shows.map(&:id))
    expect(contract.contract_payments.find_by(description: "Deposit").show_id).to be_nil
  end

  it "has nothing to change per date on a whole-contract flat fee" do
    contract = create(:contract, organization: org, draft_data: { "payment_structure" => "flat_fee",
                                                                  "payment_config" => { "settlement_basis" => "flat", "flat_fee_amount" => 2_000 } })
    expect(contract.date_term_field("show")).to be_nil
    expect(contract.date_terms_words("show", {}).first(2)).to eq([ "Flat fee", "Part of the $2,000 fee" ])
  end

  it "gives a per-event deal's date its own fee, and a $0 date no payment" do
    times = show_times.map(&:iso8601)
    contract = create(:contract, organization: org, draft_data: {
      "bookings" => show_times.map { |t| booking(t, "show") },
      "payment_structure" => "per_event",
      "payment_config" => { "settlement_basis" => "flat", "per_event_amount" => 200 },
      "payments" => show_times.map { |t| { "description" => "#{t.strftime('%b %-d')} event", "amount" => 200, "direction" => "incoming", "due_date" => t.to_date.to_s } }
    })
    contract.set_draft_date_terms!([ times.first ], value: "0", note: nil, field: :amount)
    contract.set_draft_date_terms!([ times.last ], value: "150", note: nil, field: :amount)

    expect(contract.reload.billed_draft_payments.map { |p| [ p["due_date"], p["amount"] ] }).to eq([ [ show_times.last.to_date.to_s, 150.0 ] ])
    expect(contract.draft_payments.size).to eq(2) # the deal's own list is never rewritten

    # Back to the deal's fee: its payment is back too.
    contract.set_draft_date_terms!([ times.first ], value: "200", note: nil, field: :amount)
    expect(contract.reload.billed_draft_payments.map { |p| p["amount"] }).to eq([ 200, 150.0 ])

    # Activation bills the dates as they stand.
    contract.set_draft_date_terms!([ times.first ], value: "0", note: nil, field: :amount)
    contract.update!(contract_start_date: show_times.first.to_date, contract_end_date: show_times.last.to_date)
    contract.reload.activate!
    expect(contract.contract_payments.map { |p| p.amount.to_f }).to eq([ 150.0 ])
  end

  it "matches a date's payment by the date it's for, when it's due days before" do
    contract = create(:contract, organization: org, draft_data: {
      "bookings" => show_times.map { |t| booking(t, "show") },
      "payment_structure" => "per_event",
      "payment_config" => { "settlement_basis" => "flat", "per_event_amount" => 200, "per_event_terms" => "before" },
      "payments" => show_times.map { |t| { "description" => "#{t.strftime('%b %-d')} event", "amount" => 200, "direction" => "incoming", "source" => "Per event",
                                           "due_date" => (t.to_date - 7).to_s, "event_date" => t.iso8601 } }
    })
    contract.set_draft_date_terms!([ show_times.first.iso8601 ], value: "50", note: nil, field: :amount)
    expect(contract.reload.billed_draft_payments.map { |p| p["amount"] }).to eq([ 50.0, 200 ])
  end

  it "adds the dates up on one upfront payment" do
    contract = create(:contract, organization: org, draft_data: {
      "bookings" => show_times.map { |t| booking(t, "show") },
      "payment_structure" => "per_event",
      "payment_config" => { "settlement_basis" => "flat", "per_event_amount" => 200, "per_event_timing" => "upfront" },
      "payments" => [ { "description" => "2 events @ $200.00 each, paid upfront", "amount" => 400, "direction" => "incoming", "source" => "Per event",
                        "due_date" => "2026-10-01" } ]
    })
    contract.set_draft_date_terms!([ show_times.first.iso8601 ], value: "0", note: nil, field: :amount)
    expect(contract.reload.billed_draft_payments).to eq([ { "description" => "2 events, paid upfront", "amount" => 200.0, "direction" => "incoming",
                                                            "source" => "Per event", "due_date" => "2026-10-01" } ])
  end
  describe "on the document Prepare renders" do
    let(:dates) { show_times.map { |t| t.strftime("%a %b %-d, %Y") } }

    def rents(contract)
      contract.reload.send(:license_schedule_rows).to_h { |row| [ row[:date], row[:rent] ] }.values_at(*dates)
    end

    it "prices a per-event date by its own fee, even when payments fall due before the date" do
      contract = create(:contract, organization: org, draft_data: {
        "bookings" => show_times.map { |t| booking(t, "show") },
        "payment_structure" => "per_event",
        "payment_config" => { "settlement_basis" => "flat", "per_event_amount" => 200, "per_event_terms" => "before" },
        "payments" => show_times.map { |t| { "description" => "Event", "amount" => 200, "direction" => "incoming", "source" => "Per event",
                                             "due_date" => (t.to_date - 7).to_s, "event_date" => t.iso8601 } }
      })
      contract.set_draft_date_terms!([ show_times.first.iso8601 ], value: "150", note: nil, field: :amount)
      contract.set_draft_date_terms!([ show_times.last.iso8601 ], value: "250", note: nil, field: :amount)
      expect(rents(contract)).to eq([ "$150.00", "$250.00" ])

      contract.set_draft_date_terms!([ show_times.first.iso8601 ], value: "0", note: nil, field: :amount)
      expect(rents(contract).first).to eq("$0.00")
    end

    it "prices a show's own fee on tickets minus our fee" do
      contract = create(:contract, organization: org, draft_data: {
        "bookings" => show_times.map { |t| booking(t, "show") },
        "payment_structure" => "flat_fee",
        "payment_config" => { "settlement_basis" => "revenue_minus_fee", "flat_fee_direction" => "ticket_revenue_minus_fee",
                              "flat_fee_amount" => 300, "flat_fee_basis" => "per_show" }
      })
      contract.set_draft_date_terms!([ show_times.first.iso8601 ], value: "250", note: nil, field: :amount)
      expect(rents(contract)).to eq([ "Ticket revenue less $250.00 fee", "Ticket revenue less $300.00 fee" ])
      expect(contract.send(:deal_terms_html)).to include("Dates with their own terms", "$250 fee this show (usually $300)")
    end

    it "states a show's own share" do
      contract = create(:contract, organization: org, draft_data: {
        "bookings" => show_times.map { |t| booking(t, "show") },
        "payment_structure" => "revenue_share",
        "payment_config" => { "who_sells_tickets" => "org", "settlement_basis" => "revenue_share", "revenue_our_share" => 30, "revenue_settlement" => "monthly" }
      })
      contract.set_draft_date_terms!([ show_times.last.iso8601 ], value: "40", note: nil, field: :share)
      expect(rents(contract)).to eq([ "30% of ticket sales", "40% of ticket sales" ])
    end
  end
end
