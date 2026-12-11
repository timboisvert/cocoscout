# frozen_string_literal: true

require "rails_helper"

# Stipends (Tim, 2026-12-11): the pay schedule. What each pay day covers,
# what it pays, and what a pause, an amount change, and the end do.
RSpec.describe Stipend, type: :model do
  let(:org) { create(:organization, stipends_enabled: true) }
  let(:person) { create(:person) }
  before { create(:organization_staff_member, organization: org, person: person) }

  def stipend(**attrs)
    org.stipends.create!({ person: person, title: "Marketing", amount_cents: 100_000, frequency: "monthly", pay_days: [ 1 ],
                           amount_basis: "month", pays_for: "worked", partial: "prorate", report: "none",
                           approval_required: false, starts_on: Date.new(2026, 12, 1) }.merge(attrs))
  end

  def rows(s, through:) = s.expected_payments(through: through).map { |r| [ r[:pay_on], r[:period_starts_on], r[:period_ends_on], r[:amount_cents] ] }

  it "pays on the 1st for the month before" do
    expect(rows(stipend, through: Date.new(2027, 2, 1))).to eq([
      [ Date.new(2027, 1, 1), Date.new(2026, 12, 1), Date.new(2026, 12, 31), 100_000 ],
      [ Date.new(2027, 2, 1), Date.new(2027, 1, 1), Date.new(2027, 1, 31), 100_000 ]
    ])
  end

  it "pays ahead on its start day, then on the 1st for the month to come, prorating the first" do
    s = stipend(pays_for: "ahead", starts_on: Date.new(2026, 12, 10))
    expect(rows(s, through: Date.new(2027, 1, 1))).to eq([
      [ Date.new(2026, 12, 10), Date.new(2026, 12, 10), Date.new(2026, 12, 31), 70_968 ],
      [ Date.new(2027, 1, 1), Date.new(2027, 1, 1), Date.new(2027, 1, 31), 100_000 ]
    ])
  end

  it "pays a part period in full when the stipend says so" do
    s = stipend(starts_on: Date.new(2026, 12, 10), partial: "full")
    expect(rows(s, through: Date.new(2027, 1, 1)).first.last).to eq(100_000)
  end

  it "splits $1,000 per month four times a month into $250 each time" do
    s = stipend(frequency: "times_monthly", pay_days: [ 1, 8, 15, 22 ])
    amounts = rows(s, through: Date.new(2027, 1, 22)).map(&:last)
    expect(amounts.size).to eq(7)
    expect(amounts.uniq).to eq([ 25_000 ])
  end

  it "pays the whole amount each time when the amount is for each payment" do
    s = stipend(frequency: "times_monthly", pay_days: [ 1, 8, 15, 22 ], amount_basis: "payment")
    expect(rows(s, through: Date.new(2026, 12, 31)).map(&:last).uniq).to eq([ 100_000 ])
  end

  it "pays on the last day of the month for that month" do
    s = stipend(pay_days: [ 31 ])
    expect(rows(s, through: Date.new(2027, 2, 28)).map { |r| r[0..2] }).to eq([
      [ Date.new(2026, 12, 31), Date.new(2026, 12, 1), Date.new(2026, 12, 31) ],
      [ Date.new(2027, 1, 31), Date.new(2027, 1, 1), Date.new(2027, 1, 31) ],
      [ Date.new(2027, 2, 28), Date.new(2027, 2, 1), Date.new(2027, 2, 28) ]
    ])
  end

  it "pays weekly on its day, the first week for its days" do
    s = stipend(frequency: "weekly", pay_days: [], pay_weekday: 5, amount_basis: "payment", amount_cents: 25_000)
    expect(rows(s, through: Date.new(2026, 12, 18))).to eq([
      [ Date.new(2026, 12, 4), Date.new(2026, 12, 1), Date.new(2026, 12, 3), 10_714 ],
      [ Date.new(2026, 12, 11), Date.new(2026, 12, 4), Date.new(2026, 12, 10), 25_000 ],
      [ Date.new(2026, 12, 18), Date.new(2026, 12, 11), Date.new(2026, 12, 17), 25_000 ]
    ])
  end

  it "pays every other week from the first pay day on or after its start" do
    s = stipend(frequency: "biweekly", pay_days: [], pay_weekday: 5, amount_basis: "payment", amount_cents: 50_000)
    expect(rows(s, through: Date.new(2027, 1, 1)).map(&:first)).to eq([ Date.new(2026, 12, 4), Date.new(2026, 12, 18), Date.new(2027, 1, 1) ])
  end

  it "pays nothing for the days it's paused" do
    s = stipend(paused_from: Date.new(2026, 12, 16), paused_until: Date.new(2026, 12, 31))
    expect(rows(s, through: Date.new(2027, 1, 1)).first.last).to eq(48_387) # 15 of 31 days
  end

  it "pays the new amount from the day it changes" do
    s = stipend
    s.amount_changes.create!(effective_on: Date.new(2027, 1, 1), amount_cents: 120_000)
    s.amount_changes.reset
    expect(rows(s, through: Date.new(2027, 2, 1)).map(&:last)).to eq([ 100_000, 120_000 ])
  end

  it "pays its last period through its last day" do
    s = stipend(ends_on: Date.new(2027, 1, 15))
    expect(rows(s, through: Date.new(2027, 3, 1))).to eq([
      [ Date.new(2027, 1, 1), Date.new(2026, 12, 1), Date.new(2026, 12, 31), 100_000 ],
      [ Date.new(2027, 2, 1), Date.new(2027, 1, 1), Date.new(2027, 1, 15), 48_387 ]
    ])
  end

  it "keeps a payment's amount set by hand, and the paid ones, when the terms change" do
    travel_to(Date.new(2026, 12, 2)) do
      s = stipend
      s.sync_payments!(through: Date.new(2027, 2, 1))
      first = s.payments.order(:pay_on).first
      first.update!(amount_cents: 90_000, amount_set_by_hand: true)
      s.update!(amount_cents: 150_000)
      s.sync_payments!(through: Date.new(2027, 2, 1))
      expect(s.payments.order(:pay_on).pluck(:amount_cents)).to eq([ 90_000, 150_000 ])
    end
  end

  it "records what was paid ahead past its end, to come off the next pay" do
    travel_to(Date.new(2027, 1, 2)) do
      s = stipend(pays_for: "ahead")
      s.sync_payments!(through: Date.new(2027, 1, 2))
      jan = s.payments.pay.find_by(pay_on: Date.new(2027, 1, 1))
      jan.update_columns(status: "paid_offline")
      s.end_on!(Date.new(2027, 1, 15))
      over = s.payments.overpaid.sole
      expect(over.amount_cents).to eq(-51_613) # 16 of January's 31 days
    end
  end

  it "says its terms in a sentence" do
    expect(stipend.terms_words).to eq("$1,000.00 per month, paid on the 1st of each month for the month before")
  end

  it "is for someone on staff only" do
    outsider = create(:person)
    s = org.stipends.new(person: outsider, title: "X", amount_cents: 100, frequency: "monthly", pay_days: [ 1 ], starts_on: Date.current)
    expect(s).not_to be_valid
  end
end
