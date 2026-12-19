# frozen_string_literal: true

require "rails_helper"

RSpec.describe AuditionDecision do
  let(:cycle) { create(:audition_cycle) }
  let(:person) { create(:person) }

  it "is one per person per audition" do
    described_class.create!(audition_cycle: cycle, person: person, outcome: "chosen")
    expect(described_class.new(audition_cycle: cycle, person: person, outcome: "not_this_time")).not_to be_valid
  end

  it "has news to send for Not this time, a pool, or a date, and none for labels alone" do
    decision = described_class.create!(audition_cycle: cycle, person: person, outcome: "chosen")
    expect(decision.news?).to be(false)
    decision.audition_decision_pools.create!(talent_pool: cycle.production.talent_pool)
    expect(decision.reload.news?).to be(true)
    expect(described_class.new(outcome: "not_this_time").news?).to be(true)
  end
end
