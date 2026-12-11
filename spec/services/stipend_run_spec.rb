# frozen_string_literal: true

require "rails_helper"

# Stipend payments onto the payout run (Tim, 2026-12-11): on its pay day a
# payment joins the organization's one open run as staff pay, once its
# report is approved where that applies. Taken off a draft, it waits for the
# next run. What was paid ahead past an end comes off the person's next pay.
RSpec.describe StipendRun do
  let(:manager) { create(:user) }
  let(:org) { create(:organization, :pro, stipends_enabled: true) }
  let(:andie) { create(:person, name: "Andie Nash", user: create(:user)) }
  before do
    create(:organization_role, :manager, user: manager, organization: org)
    create(:organization_staff_member, organization: org, person: andie)
  end

  def stipend(**attrs)
    org.stipends.create!({ person: andie, title: "Marketing", amount_cents: 100_000, frequency: "monthly", pay_days: [ 1 ],
                           amount_basis: "month", pays_for: "worked", partial: "prorate", report: "none",
                           approval_required: false, starts_on: Date.new(2026, 12, 1) }.merge(attrs))
  end

  def run! = StipendsDailyJob.run_for(org, on: Date.current)

  it "puts the payment on the open run on its pay day, as staff pay" do
    s = stipend
    travel_to(Date.new(2026, 12, 31)) { expect(run!).to be_empty }
    travel_to(Date.new(2027, 1, 1)) do
      added = run!
      expect(added.size).to eq(1)
      batch = PayoutBatch.current_open_draft(org)
      line = batch.payout_contributions.sole
      expect(line.category).to eq("staffing")
      expect(line.money_kind).to eq(:stipend)
      expect(line.label).to eq("Stipend: Marketing, December 2026")
      expect(line.amount_cents).to eq(100_000)
      expect(batch.items.sole.amount_cents).to eq(100_000)
      expect(s.payments.pay.find_by(pay_on: Date.new(2027, 1, 1)).state).to eq(:on_run)
      expect { run! }.not_to(change { batch.payout_contributions.count })
    end
  end

  it "waits for the report and its approval when the stipend asks for them" do
    s = stipend(report: "note", approval_required: true)
    travel_to(Date.new(2026, 12, 31)) do
      run!
      payment = s.payments.pay.order(:pay_on).first
      expect(payment.report_requested_at).to be_present
      expect(Notification.where(user: andie.user).last.kind).to eq("stipend_report_requested")
    end
    travel_to(Date.new(2027, 1, 1)) do
      expect(run!).to be_empty
      payment = s.payments.pay.order(:pay_on).first
      payment.update!(report_note: "Posts and the newsletter.", reported_at: Time.current)
      expect(run!).to be_empty
      payment.update!(approved_at: Time.current)
      expect(run!.size).to eq(1)
    end
  end

  it "never asks approval of a payment made ahead" do
    s = stipend(report: "note", approval_required: true, pays_for: "ahead")
    expect(s.approval_applies?).to be(false)
    travel_to(Date.new(2026, 12, 1)) { expect(run!.size).to eq(1) }
  end

  it "skips a payment taken off the draft until the next run" do
    stipend
    travel_to(Date.new(2027, 1, 1)) do
      run!
      batch = PayoutBatch.current_open_draft(org)
      line = batch.payout_contributions.sole
      PayoutRunRemoval.remove!(line)
      expect(batch.reload.payout_contributions).to be_empty
      expect(run!).to be_empty
    end
  end

  it "leaves skipped payments and the ones paid another way off the run" do
    s = stipend
    travel_to(Date.new(2027, 1, 1)) do
      s.sync_payments!
      s.payments.pay.find_by(pay_on: Date.new(2027, 1, 1)).update!(status: "paid_offline")
      expect(run!).to be_empty
    end
  end

  it "takes what was paid ahead past the end off the person's next pay" do
    s = stipend(pays_for: "ahead")
    travel_to(Date.new(2027, 1, 1)) do
      run!
      s.end_on!(Date.new(2027, 1, 15))
      over = s.payments.overpaid.sole
      expect(over.amount_cents).to eq(-51_613)
      StipendRun.take_overpaid!(org, PayoutBatch.current_open_draft(org))
      batch = PayoutBatch.current_open_draft(org)
      # December (paid ahead on its start day) and January, less the 16 days after the end.
      expect(batch.items.sole.amount_cents).to eq(200_000 - 51_613)
    end
  end

  it "says nothing about stipends while they're off" do
    stipend
    org.update!(stipends_enabled: false)
    travel_to(Date.new(2027, 1, 1)) do
      expect { StipendsDailyJob.perform_now }.not_to(change { PayoutContribution.count })
    end
  end
end
