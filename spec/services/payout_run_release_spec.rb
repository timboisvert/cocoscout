# frozen_string_literal: true

require "rails_helper"

# "Take back" on a run that's been paid except for people who can't be paid
# yet (Tim, 2026-11-30: "We have some people who are never gonna put their
# info in... stars and garters should be able to just choose to take that
# back"). The line leaves the run the way a draft run would let go of it, and
# the money the run had set aside becomes credit toward the next run.
RSpec.describe PayoutRunRelease do
  let(:owner) { create(:user) }
  let(:org) { create(:organization, :pro, owner: owner) }

  def sent!(batch)
    batch.update_columns(status: "partially_paid", funding_status: "succeeded")
    batch
  end

  describe "a contract payment" do
    let(:person) { create(:person, name: "Pavlov Person") }
    let(:contractor) { create(:contractor, organization: org, person: person, name: "Pavlov") }
    let(:production) { create(:production, organization: org, production_type: "third_party") }
    let(:contract) { create(:contract, :active, organization: org, production: production, contractor: contractor, contractor_name: "Pavlov") }
    let!(:share) do
      create(:contract_payment, :outgoing, contract: contract, description: "Oct 11 — 50% to them", amount: 240, due_date: Date.new(2026, 10, 11))
    end
    let!(:booth) do
      create(:contract_payment, contract: contract, direction: "incoming", amount: 50, description: "Booth Tech",
                                settlement_method: "payout_deduction", due_date: Date.new(2026, 10, 11))
    end

    it "comes back with the charge netted out of it, as credit for what the run set aside" do
      ContractorPayoutRunService.add_contract_payment!(share)
      batch = sent!(PayoutBatch.current_open_draft(org))
      expect(batch.items.sole.amount_cents).to eq(19_000)
      expect(booth.reload).to be_status_paid
      contribution = share.payout_contribution
      expect(described_class.take_back_kind(contribution)).to eq(:contract_payment)
      # The charge's own negative line is never the thing to take back.
      expect(described_class.takeable?(PayoutContribution.find_by(source: booth))).to be(false)

      expect(described_class.take_back!(contribution)).to eq(19_000)

      expect(share.reload).not_to be_in_payout_run
      expect(share).to be_status_pending
      expect(booth.reload).to be_status_pending
      expect(PayoutFundingCredit.available_cents(org)).to eq(19_000)
      expect(PayoutLedgerEntry.where(payee: person).sum(:amount_cents)).to eq(0)
      expect(batch.reload.items).to be_empty
      expect(batch.status).to eq("completed")
    end

    it "leaves a paid payee, a draft run, and a run still being funded alone" do
      ContractorPayoutRunService.add_contract_payment!(share)
      batch = PayoutBatch.current_open_draft(org)
      contribution = share.payout_contribution
      expect(described_class.takeable?(contribution)).to be(false) # a draft has "Take out of this run"

      batch.update_columns(status: "funding")
      expect(described_class.takeable?(contribution)).to be(false)

      sent!(batch).items.sole.update_columns(status: "paid", paid_at: Time.current)
      expect(described_class.takeable?(contribution.reload)).to be(false)
      expect(described_class.take_back!(contribution)).to eq(0)
      expect(share.reload).to be_in_payout_run
    end
  end

  describe "staff pay and a show payout on the same run" do
    let(:person) { create(:person, name: "Dual Dana") }
    let!(:member) { create(:organization_staff_member, organization: org, person: person, hourly_rate_cents: 2000) }
    let(:production) { create(:production, organization: org) }

    before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

    def staff_pay!
      StaffPayRunService.add_lines!(organization: org, created_by: owner,
                                    lines: [ { staff_member: member, hours: 5, bonus_cents: 1_500,
                                               reimbursement_cents: 0, tips_cents: 0 } ]).batch
    end

    def show_pay!
      show = create(:show, production: production, event_type: :show, date_and_time: 2.days.ago)
      payout = ShowPayout.create!(show: show, status: "awaiting_payout", calculated_at: Time.current, total_payout: 200)
      line = ShowPayoutLineItem.create!(show_payout: payout, payee: person, amount: 200)
      PerformerPayoutRunService.add_show_payout!(payout)
      line
    end

    it "takes the staff pay back whole, into Pay People, and leaves the show payout on the run" do
      batch = staff_pay!
      show_pay!
      sent!(batch)
      item = batch.reload.items.sole
      expect(item.amount_cents).to eq(31_500)
      staff_line = item.payout_contributions.find { |c| c.category == "staffing" }
      expect(described_class.take_back_kind(staff_line)).to eq(:staff_pay)

      expect(described_class.take_back!(staff_line)).to eq(11_500)

      expect(item.reload.payout_contributions.map(&:category)).to eq([ "performer" ])
      expect(item.amount_cents).to eq(20_000)
      expect(org.payout_balance_cents_for(person, category: "staffing")).to eq(0)
      expect(PayoutFundingCredit.available_cents(org)).to eq(11_500)
      expect(JSON.parse(PayDraft.read(org))["lines"][member.id.to_s]).to include("bonus" => "15.00")
      expect(batch.reload.status).to eq("partially_paid")
    end

    it "takes the show payout back alone: still owed, staff pay untouched" do
      batch = staff_pay!
      line = show_pay!
      sent!(batch)
      item = batch.reload.items.sole

      expect(described_class.take_back!(line.payout_contribution)).to eq(20_000)

      expect(item.reload.amount_cents).to eq(11_500)
      expect(line.reload).not_to be_paid
      expect(org.payout_balance_cents_for(person, category: "performer")).to eq(20_000)
      expect(PayoutFundingCredit.available_cents(org)).to eq(20_000)
    end
  end
end
