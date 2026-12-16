# frozen_string_literal: true

require "rails_helper"

RSpec.describe SuperadminFinancesHelper, type: :helper do
  around { |example| travel_to(Time.zone.local(2026, 12, 16, 15, 0)) { example.run } }

  let(:comp_end) { Time.zone.local(2026, 12, 30, 10, 30) }
  let(:org) { create(:organization, comped_until: comp_end) }

  describe "#plan_words for a comp with an end" do
    it "says only when it ends while nothing paid follows" do
      expect(helper.plan_words(org)).to eq("Plan comped until Dec 30 · usage billed")
    end

    it "says the paid plan that follows" do
      org.update!(subscription_status: "trialing", subscription_interval: "year", subscription_current_period_end: comp_end)

      expect(helper.plan_words(org)).to eq("Plan comped until Dec 30, then Pro, yearly · usage billed")
    end

    it "says Pro on the monthly bill follows" do
      org.update!(pro_monthly_from: comp_end)

      expect(helper.plan_words(org)).to eq("Plan comped until Dec 30, then Pro, monthly · usage billed")
    end

    it "names no plan after it once that plan is canceled" do
      org.update!(subscription_status: "trialing", subscription_interval: "year", subscription_canceled_at: Time.current)

      expect(helper.plan_words(org)).to eq("Plan comped until Dec 30 · usage billed")
    end
  end
end
