# frozen_string_literal: true

require "rails_helper"

# Stipend settings: for each choice, the options offered and the default.
RSpec.describe StipendRules, type: :model do
  let(:org) { create(:organization) }

  it "offers every option, on the defaults, before anything is saved" do
    rules = described_class.for(org)
    expect(rules.offered("frequency")).to eq(StipendRules::OPTIONS["frequency"])
    expect(rules.default("frequency")).to eq("monthly")
    expect(rules.default("pays_for")).to eq("worked")
    expect(rules.fixed?("frequency")).to be(false)
  end

  it "keeps the options ticked, and moves a default that isn't offered to the first one that is" do
    described_class.write!(org, enabled: true, offered: { "frequency" => %w[weekly biweekly], "pays_for" => %w[ahead] },
                                defaults: { "frequency" => "monthly", "pays_for" => "worked" })
    rules = described_class.for(org.reload)
    expect(org.stipends_enabled?).to be(true)
    expect(rules.offered("frequency")).to eq(StipendRules::OPTIONS["frequency"] & %w[weekly biweekly])
    expect(rules.default("frequency")).to eq(rules.offered("frequency").first)
    expect(rules.fixed?("pays_for")).to be(true)
    expect(rules.default("pays_for")).to eq("ahead")
  end

  it "offers every option when none is ticked" do
    described_class.write!(org, enabled: true, offered: { "report" => [] }, defaults: {})
    expect(described_class.for(org.reload).offered("report")).to eq(StipendRules::OPTIONS["report"])
  end

  it "reads pay days, with last for the last day of the month" do
    described_class.write!(org, enabled: true, offered: {}, defaults: {}, times_days: "1, 10, last", twice_days: %w[15 31])
    rules = described_class.for(org.reload)
    expect(rules.times_days).to eq([ 1, 10, 31 ])
    expect(rules.twice_days).to eq([ 15, 31 ])
    expect(StipendRules.days_words([ 15, 31 ])).to eq("the 15th and the last day")
  end
end
