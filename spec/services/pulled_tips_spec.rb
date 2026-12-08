# frozen_string_literal: true

require "rails_helper"

# Tim, 2026-11-28: tips pulled from Settle up showed on Pay People with no
# date, and a line already on a run came back in the draft, ready to be paid
# a second time.
RSpec.describe PulledTips do
  let(:org) { create(:organization, :pro) }
  let(:miles) { create(:person, name: "Miles") }
  let!(:member) { create(:organization_staff_member, organization: org, person: miles) }

  def settled(date)
    SettlementDay.create!(organization: org, date: date, status: "settled", settled_at: Time.current)
  end

  def share(date, cents, **attrs)
    settled(date).tip_shares.create!({ person: miles, amount_cents: cents, method: "payout", source: "computed" }.merge(attrs))
  end

  def on_a_run(*shares)
    batch = create(:payout_batch, organization: org, status: "funding")
    cents = shares.sum(&:amount_cents)
    item = PayoutBatchItem.create!(payout_batch: batch, payee: miles, amount_cents: cents, status: "pending")
    line = PayoutContribution.create!(payout_batch: batch, payout_batch_item: item, payee: miles, amount_cents: cents, label: "Tips", category: "staffing",
                                      worksheet: shares.map { |s| { "date" => s.day_iso, "amount_cents" => s.amount_cents } })
    shares.each { |s| s.update!(payout_contribution: line) }
    line
  end

  describe ".day" do
    it "reads a day kept as text as the latest such day on or before it was written" do
      expect(described_class.day("Nov 18", near: Date.new(2026, 11, 28))).to eq("2026-11-18")
      expect(described_class.day("Dec 30", near: Date.new(2027, 1, 2))).to eq("2026-12-30")
      expect(described_class.day("Feb 29", near: Date.new(2029, 3, 1))).to eq("2028-02-29")
    end

    it "leaves a real date, an empty one, and anything else as it came" do
      expect(described_class.day("2026-11-18")).to eq("2026-11-18")
      expect(described_class.day("")).to eq("")
      expect(described_class.day("last Tuesday")).to eq("last Tuesday")
    end
  end

  describe ".clean" do
    it "gives a waiting share's day its real date and keeps it on the line" do
      waiting = share(Date.current - 3, 2_622)
      lines = { member.id.to_s => { "tips" => "26.22", "tips_sheet" => [ "#{waiting.day_label}|26.22" ], "tip_share_ids" => [ waiting.id.to_s ] } }

      cleaned, left_off = described_class.clean(lines, org)

      expect(cleaned[member.id.to_s]).to eq("tips" => "26.22", "tips_sheet" => [ "#{waiting.day_iso}|26.22" ], "tip_share_ids" => [ waiting.id.to_s ])
      expect(left_off).to be_empty
      expect(lines[member.id.to_s]["tips_sheet"]).to eq([ "#{waiting.day_label}|26.22" ])
    end

    it "brings back a day the worksheet lost, from the share of the same amount" do
      first = share(Date.current - 4, 2_622)
      second = share(Date.current - 2, 13_599)
      lines = { member.id.to_s => { "tips" => "162.21", "tips_sheet" => [ "|26.22", "|135.99" ], "tip_share_ids" => [ first.id.to_s, second.id.to_s ] } }

      cleaned, = described_class.clean(lines, org)

      expect(cleaned[member.id.to_s]["tips_sheet"]).to eq([ "#{first.day_iso}|26.22", "#{second.day_iso}|135.99" ])
    end

    # What Stars & Garters' draft held on 2026-11-28: three days already on
    # the run being funded, beside hours not yet paid.
    it "takes off the days already on a run, with their money, and keeps the rest of the line" do
      paid = [ share(Date.current - 10, 2_622), share(Date.current - 8, 13_599), share(Date.current - 7, 9_723) ]
      on_a_run(*paid)
      waiting = share(Date.current - 1, 1_325)
      lines = { member.id.to_s => {
        "time_entry_ids" => %w[317 319], "bonus" => "20.00", "tips" => "272.69",
        "tips_sheet" => paid.map { |s| "#{s.day_label}|#{format('%.2f', s.amount_cents / 100.0)}" } + [ "#{waiting.day_iso}|13.25" ],
        "tip_share_ids" => (paid + [ waiting ]).map { |s| s.id.to_s }
      } }

      cleaned, left_off = described_class.clean(lines, org)

      expect(cleaned[member.id.to_s]).to eq("time_entry_ids" => %w[317 319], "bonus" => "20.00", "tips" => "13.25",
                                            "tips_sheet" => [ "#{waiting.day_iso}|13.25" ], "tip_share_ids" => [ waiting.id.to_s ])
      expect(left_off.map(&:date)).to eq(paid.map { |s| s.settlement_day.date })
      expect(left_off.sum(&:amount_cents)).to eq(25_944)
    end

    it "empties the tips when every day is already on a run" do
      paid = share(Date.current - 5, 5_000)
      on_a_run(paid)
      lines = { member.id.to_s => { "tips" => "50.00", "tips_sheet" => [ "#{paid.day_iso}|50.00" ], "tip_share_ids" => [ paid.id.to_s ] } }

      cleaned, = described_class.clean(lines, org)

      expect(cleaned[member.id.to_s]).to eq("tips" => "", "tips_sheet" => [], "tip_share_ids" => [])
    end

    it "takes off a day that is open again in Settle up, and a cash day from the cash sheet" do
      reopened = share(Date.current - 3, 4_000)
      reopened.settlement_day.update!(status: "open")
      cash = share(Date.current - 2, 1_000, method: "cash")
      on_a_run(cash)
      lines = { member.id.to_s => { "tips" => "40.00", "tips_sheet" => [ "#{reopened.day_iso}|40.00" ], "cash_tips" => "10.00",
                                    "cash_tips_sheet" => [ "#{cash.day_iso}|10.00" ], "tip_share_ids" => [ reopened.id.to_s, cash.id.to_s ] } }

      cleaned, = described_class.clean(lines, org)

      expect(cleaned[member.id.to_s]).to include("tips" => "", "tips_sheet" => [], "cash_tips" => "", "cash_tips_sheet" => [], "tip_share_ids" => [])
    end

    it "leaves days typed by hand alone, and ignores another organization's share" do
      other = create(:organization, :pro)
      theirs = SettlementDay.create!(organization: other, date: Date.current - 2, status: "settled", settled_at: Time.current)
                            .tip_shares.create!(person: miles, amount_cents: 900, method: "payout", source: "computed")
      lines = { member.id.to_s => { "tips" => "34.00", "tips_sheet" => [ "#{(Date.current - 2).iso8601}|9.00", "|25.00" ], "tip_share_ids" => [ theirs.id.to_s ] } }

      cleaned, left_off = described_class.clean(lines, org)

      expect(cleaned[member.id.to_s]).to eq("tips" => "34.00", "tips_sheet" => [ "#{(Date.current - 2).iso8601}|9.00", "|25.00" ], "tip_share_ids" => [])
      expect(left_off).to be_empty
    end
  end
end
