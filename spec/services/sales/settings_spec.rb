# frozen_string_literal: true

require "rails_helper"

RSpec.describe Sales::Settings do
  describe ".url" do
    it "is on the sales domain once there is one" do
      allow(described_class).to receive(:host).and_return("trycocoscout.test")

      expect(described_class.url("/l/abc")).to eq("https://trycocoscout.test/l/abc")
    end

    # Production before the domain was set up: changing a sales text failed
    # (Tim, 2026-12-16), since every preview writes these links.
    it "is on our own site until then" do
      allow(described_class).to receive(:host).and_return(nil)

      expect(described_class.url("/l/abc")).to eq(described_class.main_site("/l/abc"))
      expect(described_class.url("/l/abc")).to end_with("/l/abc").and start_with("http")
    end
  end
end
