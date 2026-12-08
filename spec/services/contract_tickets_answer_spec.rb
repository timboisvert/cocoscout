# frozen_string_literal: true

require "rails_helper"

# The Tickets step's one answer, read out of and written back into what a
# contract has always stored: who sells, the contractor's link, and the
# ticketing hash.
RSpec.describe ContractTicketsAnswer do
  let(:org) { create(:organization, :pro) }
  let(:tiers) { [ { "name" => "General", "price" => 20, "quantity" => 60 } ] }

  def read(who:, ticketing: {}, answered: true, contractor_url: nil)
    described_class.read(who: who, answered: answered, ticketing: ticketing, contractor_url: contractor_url, organization: org)
  end

  describe ".read" do
    before { enable_ticketing(org) }

    it "reads each of the four answers from the stored seller and ticketing" do
      expect(read(who: "org", ticketing: { "cocoscout" => "on_sale", "tiers" => tiers }).answer).to eq("cocoscout")
      expect(read(who: "org", ticketing: { "cocoscout" => "setup_only" }).answer).to eq("cocoscout")
      expect(read(who: "org", ticketing: { "cocoscout" => "none", "tickets_url" => "https://a.example/t" }).answer).to eq("elsewhere")
      expect(read(who: "contractor").answer).to eq("contractor")
      expect(read(who: nil).answer).to eq("none")
      expect(read(who: nil, answered: false).answer).to be_nil
    end

    it "keeps each answer's own link, and whether sales open" do
      expect(read(who: "org", ticketing: { "cocoscout" => "none", "tickets_url" => "https://a.example/t" }).url).to eq("https://a.example/t")
      expect(read(who: "contractor", contractor_url: "https://b.example/t").url).to eq("https://b.example/t")
      expect(read(who: "org", ticketing: { "cocoscout" => "on_sale" }).open_sales).to be(true)
      expect(read(who: "org", ticketing: { "cocoscout" => "setup_only" }).open_sales).to be(false)
    end

    it "reads an older contract's list-on-CocoScout switch as set up with sales closed" do
      answer = read(who: "org", ticketing: { "list_on_cocoscout" => true, "tiers" => tiers })
      expect([ answer.answer, answer.open_sales ]).to eq([ "cocoscout", false ])
      expect(read(who: "org", ticketing: { "tiers" => tiers }).answer).to eq("elsewhere")
    end

    it "has no answer for On CocoScout once ticketing isn't enabled, so it's chosen again" do
      TicketingProfile.for(org).update!(enabled: false)
      expect(read(who: "org", ticketing: { "cocoscout" => "on_sale", "tiers" => tiers }.merge({})).answer).to be_nil
      expect(read(who: "org", ticketing: { "cocoscout" => "none" }).answer).to eq("elsewhere")
    end
  end

  describe "what it stores" do
    def from(answer:, url: nil, tiers: [], open_sales: true)
      described_class.from_params(answer: answer, url: url, open_sales: open_sales ? "1" : "0",
                                  ticketing_json: { tiers: tiers, discounts: [] }.to_json)
    end

    it "stores On CocoScout as us selling, with the tiers, on sale or set up" do
      answer = from(answer: "cocoscout", tiers: tiers)
      expect(answer.who_sells).to eq("org")
      expect(answer.ticketing.values_at("cocoscout", "list_on_cocoscout")).to eq([ "on_sale", true ])
      expect(answer.ticketing["tiers"].first["name"]).to eq("General")
      expect(from(answer: "cocoscout", tiers: tiers, open_sales: false).ticketing["cocoscout"]).to eq("setup_only")
      # Nothing to sell yet: sales can't open, whatever the switch said.
      expect(from(answer: "cocoscout", tiers: []).ticketing["cocoscout"]).to eq("setup_only")
    end

    it "stores the other answers with no tiers or codes, and the link where it belongs" do
      elsewhere = from(answer: "elsewhere", url: "www.eventbrite.com/e/1", tiers: tiers)
      expect(elsewhere.who_sells).to eq("org")
      expect(elsewhere.ticketing).to include("tiers" => [], "cocoscout" => "none", "tickets_url" => "https://www.eventbrite.com/e/1")
      expect(elsewhere.contractor_url).to be_nil

      contractor = from(answer: "contractor", url: "https://www.eventbrite.com/e/2")
      expect(contractor.who_sells).to eq("contractor")
      expect(contractor.contractor_url).to eq("https://www.eventbrite.com/e/2")
      expect(contractor.ticketing).not_to have_key("tickets_url")

      expect(from(answer: "none").who_sells).to be_nil
      expect(from(answer: "nonsense").answered?).to be(false)
    end

    it "merges into a deal's config without touching the rest of it" do
      config = from(answer: "contractor", url: "https://b.example/t").merge_into("flat_fee_amount" => 500, "who_sells_tickets" => "org")
      expect(config).to eq("flat_fee_amount" => 500, "who_sells_tickets" => "contractor", "contractor_tickets_url" => "https://b.example/t")
    end
  end

  describe "#problem" do
    def answer(kind, tiers: [])
      described_class.new(answer: kind, url: nil, tiers: tiers, discounts: [], open_sales: true)
    end

    it "needs an answer the organization can give" do
      expect(answer(nil).problem(org)).to eq("Choose where people get tickets for these nights.")
      expect(answer("cocoscout", tiers: tiers).problem(org)).to include("Ticketing isn't enabled")
      expect(answer("elsewhere").problem(org)).to be_nil
      expect(described_class.offered(org)).to eq(%w[elsewhere contractor none])
    end

    it "needs a tier on CocoScout only while the organization requires tickets to be entered" do
      enable_ticketing(org)
      expect(described_class.offered(org)).to eq(%w[cocoscout elsewhere contractor none])
      expect(answer("cocoscout").problem(org)).to eq("Add at least one ticket tier to sell these nights on CocoScout.")
      expect(answer("cocoscout", tiers: tiers).problem(org)).to be_nil

      org.update!(contracts_require_tickets: false)
      expect(answer("cocoscout").problem(org)).to be_nil
    end
  end
end
