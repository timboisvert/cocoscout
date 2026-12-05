# frozen_string_literal: true

require "rails_helper"

# A contract's payments in the words of the side it was written with (Tim,
# 2026-12-05: "50% to you minus $50 for Booth Tech"). The shapes here are
# the ones production contracts use, Abyssal Zone Collective's among them:
# ticket revenue less a fee per show, settled by the week, with rehearsals
# taken out of the first week.
RSpec.describe ContractorPaymentLines do
  let(:org) { create(:organization, :pro, name: "Stars & Garters") }
  let(:share_deal) do
    { "payment_structure" => "revenue_share",
      "payment_config" => { "revenue_our_share" => "50", "revenue_their_share" => "50", "revenue_settlement" => "same_day", "who_sells_tickets" => "org" },
      "services" => [ { "name" => "Booth Tech", "unit_price" => 25.0, "unit" => "hourly", "direction" => "incoming", "settlement" => "payout_deduction", "per_event" => true } ] }
  end
  let(:contract) { create(:contract, :active, organization: org, contractor_name: "Dan Feltey", draft_data: share_deal) }
  let(:day) { Date.new(2027, 3, 12) }

  def pays_them(description, amount, due:, **attrs)
    create(:contract_payment, contract: contract, direction: "outgoing", description: description, amount: amount, due_date: due, **attrs)
  end

  def charge(description, amount, due:, **attrs)
    create(:contract_payment, contract: contract, direction: "incoming", settlement_method: "payout_deduction", description: description,
                              amount: amount, due_date: due, **attrs)
  end

  def lines(who: "you") = described_class.new(contract.reload, who: who)

  it "says what is taken out of a share that has been paid, and shows what moved" do
    share = pays_them("Mar 12 — 50% to them", 80, due: day, status: "paid", paid_date: day + 3)
    charge("Booth Tech — Mar 12, 2027", 50, due: day, status: "paid", payment_method: "payout_deduction", paid_date: day + 3)
    pays_them("Mar 26 — 50% to them", 0, due: day + 14, amount_tbd: true)

    line = lines.paid_to.find { |row| row.payment == share }
    expect(line.words).to eq("50% to you ($80), minus $50 for Booth Tech")
    expect(line.amount_words).to eq("$30.00")
    expect(lines.paid_total).to eq(30.0)

    booth = lines.paid_by.sole
    expect(booth.words).to eq("Booth Tech")
    expect(booth.settled).to eq("Taken out of the Mar 12 payment")
  end

  it "says what will come out of a share that waits on ticket sales" do
    share = pays_them("Mar 12 — 50% to them", 0, due: day, amount_tbd: true)
    charge("Booth Tech — Mar 12, 2027", 50, due: day)
    charge("Rehearsal — Mar 10, 2027", 62.5, due: day - 2)

    line = lines.paid_to.find { |row| row.payment == share }
    expect(line.words).to eq("50% to you, minus $62.50 for Rehearsal and $50 for Booth Tech")
    expect(line.amount_words).to eq("To be worked out")
    expect(line.net).to be_nil
    expect(lines.coming_unknown?).to be(true)
    expect(lines.paid_by.map(&:settled)).to all(eq("Comes out of the Mar 12 payment"))
  end

  it "says what is still owed when the charges come to more than the share" do
    pays_them("Mar 12 — 50% to them", 30, due: day)
    charge("Rehearsal — Mar 10, 2027", 100, due: day - 2)

    line = lines.paid_to.sole
    expect(line.words).to eq("50% to you ($30), minus $100 for Rehearsal. $70 of that is still owed")
    expect(line.amount_words).to eq("$0.00")
  end

  it "words a week of ticket revenue less the fee, with the rehearsals taken out of it" do
    contract.update!(draft_data: { "payment_structure" => "flat_fee",
                                   "payment_config" => { "flat_fee_direction" => "ticket_revenue_minus_fee", "flat_fee_amount" => "250", "flat_fee_basis" => "per_show",
                                                         "flat_fee_settlement" => "weekly", "who_sells_tickets" => "org",
                                                         "event_rates" => [ { "event_type" => "rehearsal", "unit" => "hourly", "amount" => 25.0, "direction" => "incoming", "settlement" => "payout_deduction" } ] } })
    week = pays_them("Ticket revenue less $750.00 fee — week of Aug 16", 0, due: Date.new(2027, 8, 22), amount_tbd: true)
    pays_them("Ticket revenue less $1250.00 fee — week of Aug 23", 0, due: Date.new(2027, 8, 29), amount_tbd: true)
    [ 9, 10, 11 ].each { |d| charge("Rehearsal — Aug #{d}, 2027", 100, due: Date.new(2027, 8, d)) }

    words = lines.paid_to.to_h { |row| [ row.payment.due_date, row.words ] }
    expect(words[week.due_date]).to eq("Ticket revenue for the week of Aug 16, minus the $750 fee and $300 for Rehearsal")
    expect(words[Date.new(2027, 8, 29)]).to eq("Ticket revenue for the week of Aug 23, minus the $1,250 fee")
    expect(lines.deal_words).to eq("You keep the ticket revenue, settled each week, minus a $250 fee per show and Rehearsal at $25 per hour")
  end

  it "names the organization where its own words say us, and the contractor for someone else on the contract" do
    pays_them("Oct 23 — 50% to us", 145, due: Date.new(2026, 10, 23), status: "paid", paid_date: Date.new(2026, 10, 25))
    pays_them("Revenue Share - Event 1 (50% to them)", 60, due: Date.new(2026, 11, 1))

    expect(lines.paid_to.map(&:words)).to contain_exactly("50% to Stars & Garters", "Revenue Share - Event 1 (50% to you)")
    expect(lines(who: "Dan Feltey").paid_to.map(&:words)).to include("Revenue Share - Event 1 (50% to Dan Feltey)")
    expect(lines(who: "Dan Feltey").deal_words).to eq("Revenue share: 50% to Dan Feltey, 50% to Stars & Garters, minus Booth Tech at $25 per hour")
  end

  it "says what is folded into a payment of theirs, and how one was paid" do
    contract.update!(draft_data: { "payment_structure" => "per_event",
                                   "payment_config" => { "per_event_amount" => "300", "per_event_direction" => "incoming", "per_event_timing" => "per_event" },
                                   "services" => [ { "name" => "Booth Tech", "unit_price" => 25.0, "unit" => "hourly", "direction" => "incoming", "settlement" => "direct", "per_event" => true } ] })
    create(:contract_payment, contract: contract, direction: "incoming", description: "Feb 5 event", amount: 350, due_date: Date.new(2027, 2, 5),
                              components: [ { "kind" => "service", "name" => "Booth Tech", "amount" => 50.0, "billed_for" => "2027-02-05" } ])
    create(:contract_payment, contract: contract, direction: "incoming", description: "Jan 29 event", amount: 300, due_date: Date.new(2027, 1, 29),
                              status: "paid", paid_date: Date.new(2027, 1, 29), payment_method: "check")

    rows = lines.paid_by
    expect(rows.map(&:words)).to eq([ "Jan 29 event", "Feb 5 event, including $50 for Booth Tech" ])
    expect(rows.first.settled).to eq("Paid by check")
    expect(rows.last.settled).to eq("Due Feb 5")
    expect(lines.owed_later + lines.owed_now).to eq(350.0)
    expect(lines.deal_words).to eq("You pay Stars & Garters $300 per event, paid event by event, plus Booth Tech at $25 per hour")
  end

  it "leaves a range of dates someone typed as they typed it" do
    create(:contract_payment, contract: contract, direction: "incoming", description: "May 08 - May 13, 2026", amount: 1_000, due_date: Date.new(2026, 5, 13))
    create(:contract_payment, contract: contract, direction: "incoming", description: "Booth Tech — May 13, 2026", amount: 50, due_date: Date.new(2026, 5, 13), settlement_method: "direct")
    expect(lines.paid_by.map(&:words)).to contain_exactly("May 08 - May 13, 2026", "Booth Tech")
  end

  it "has no deal line for a deal written by hand" do
    contract.update!(draft_data: { "payment_structure" => "custom" })
    expect(lines.deal_words).to be_nil
  end
end
