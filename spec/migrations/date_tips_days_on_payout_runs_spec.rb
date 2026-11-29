# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261128180000_date_tips_days_on_payout_runs")

# Tim, 2026-11-28: tips pulled from Settle up were kept on a run as "Nov 14",
# text with no year. Every one gets its real date, on paid runs too.
RSpec.describe DateTipsDaysOnPayoutRuns do
  let(:org) { create(:organization, :pro) }
  let(:miles) { create(:person) }

  def migrate!
    ActiveRecord::Migration.suppress_messages { described_class.new.up }
  end

  def tips_line(worksheet, created_at: Time.zone.local(2026, 11, 22, 12), status: "completed", label: "Tips")
    batch = create(:payout_batch, organization: org, status: status)
    cents = worksheet.sum { |entry| entry["amount_cents"] }
    item = PayoutBatchItem.create!(payout_batch: batch, payee: miles, amount_cents: cents.abs, status: "pending")
    line = PayoutContribution.create!(payout_batch: batch, payout_batch_item: item, payee: miles, amount_cents: cents, label: label, category: "staffing", worksheet: worksheet)
    line.update_columns(created_at: created_at)
    line
  end

  def tied_share(line, date, cents, paid: nil)
    day = SettlementDay.create!(organization: org, date: date, status: "settled", settled_at: Time.current)
    share = day.tip_shares.create!(person: miles, amount_cents: cents, method: "payout", source: "computed")
    share.update_columns(payout_contribution_id: line.id, paid_cents: paid)
    share
  end

  it "dates each day from the Settle up day its share is tied to, and changes nothing else" do
    line = tips_line([ { "date" => "Nov 18", "amount_cents" => 2_622 }, { "date" => "Nov 20", "amount_cents" => 13_599 } ])
    tied_share(line, Date.new(2026, 11, 18), 2_622)
    tied_share(line, Date.new(2026, 11, 20), 13_599)
    was = line.reload.updated_at

    migrate!

    expect(line.reload).to have_attributes(amount_cents: 16_221, updated_at: was,
                                           worksheet: [ { "date" => "2026-11-18", "amount_cents" => 2_622 }, { "date" => "2026-11-20", "amount_cents" => 13_599 } ])
    expect(line.covered_date_range).to eq([ Date.new(2026, 11, 18), Date.new(2026, 11, 20) ])
  end

  it "dates a day whose share has let go of the line from when the line was written, across New Year" do
    line = tips_line([ { "date" => "Dec 30", "amount_cents" => 4_000 } ], created_at: Time.zone.local(2027, 1, 3, 12))

    migrate!

    expect(line.reload.worksheet).to eq([ { "date" => "2026-12-30", "amount_cents" => 4_000 } ])
  end

  it "brings back a day the worksheet had lost, from the tied share of the same amount" do
    line = tips_line([ { "date" => nil, "amount_cents" => 3_000 }, { "date" => "2026-11-19", "amount_cents" => 1_800 } ])
    tied_share(line, Date.new(2026, 11, 19), 1_800)
    tied_share(line, Date.new(2026, 11, 21), 5_000, paid: 2_000)

    migrate!

    expect(line.reload.worksheet).to eq([ { "date" => "2026-11-21", "amount_cents" => 3_000 }, { "date" => "2026-11-19", "amount_cents" => 1_800 } ])
  end

  it "leaves real dates, days typed with no date, and lines with no worksheet alone" do
    dated = tips_line([ { "date" => "2026-11-04", "amount_cents" => 3_832 }, { "date" => nil, "amount_cents" => 500 } ])
    bare = tips_line([ { "date" => "2026-11-05", "amount_cents" => 100 } ], label: "Bonus")
    bare.update_columns(worksheet: nil)

    migrate!

    expect(dated.reload.worksheet).to eq([ { "date" => "2026-11-04", "amount_cents" => 3_832 }, { "date" => nil, "amount_cents" => 500 } ])
    expect(bare.reload.worksheet).to be_nil
  end
end
