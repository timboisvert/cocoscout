# frozen_string_literal: true

require "rails_helper"

RSpec.describe PublicKeyService do
  describe ".generate" do
    it "generates a valid key from a name" do
      key = described_class.generate("John Smith")
      expect(key).to match(/\A[a-z0-9][a-z0-9-]{2,29}\z/)
    end

    it "handles special characters in name" do
      key = described_class.generate("José García-López")
      expect(key).to match(/\A[a-z0-9][a-z0-9-]{2,29}\z/)
    end

    it "truncates long names" do
      key = described_class.generate("A" * 100)
      expect(key.length).to be <= 30
    end

    it "adds suffix for duplicate keys" do
      person = create(:person, name: "Test Person")
      # Generate a key that would conflict
      new_key = described_class.generate(person.name)
      expect(new_key).not_to eq(person.public_key)
    end
  end

  describe ".validate" do
    it "returns available true for valid unique key" do
      result = described_class.validate("unique-test-key")
      expect(result[:available]).to be true
    end

    it "returns available false for too short key" do
      result = described_class.validate("ab")
      expect(result[:available]).to be false
      expect(result[:message]).to include("3-30 characters")
    end

    it "returns available false for invalid characters" do
      result = described_class.validate("Test Key!")
      expect(result[:available]).to be false
    end

    it "returns available false for key starting with hyphen" do
      result = described_class.validate("-test-key")
      expect(result[:available]).to be false
    end

    it "returns available false for taken key" do
      person = create(:person)
      result = described_class.validate(person.public_key)
      expect(result[:available]).to be false
      expect(result[:message]).to include("taken")
    end

    context "with exclude_entity" do
      it "allows current entity's own key" do
        person = create(:person)
        result = described_class.validate(person.public_key, exclude_entity: person)
        expect(result[:available]).to be false
        expect(result[:message]).to include("already your current")
      end
    end
  end

  # People, groups, and productions share one run of addresses, and each
  # model's own check only looks at its own kind.
  describe ".taken_by_another_kind?" do
    let!(:person) { create(:person, public_key: "danamorris") }
    let!(:group) { create(:group, public_key: "thetroupe") }
    let!(:production) { create(:production, public_key: "thebigshow") }

    it "is false for a record's own address" do
      expect([ person, group, production ].map { |record| described_class.taken_by_another_kind?(record) }).to all(be false)
    end

    it "is true for an address another kind holds, whatever its case" do
      person.public_key = "TheBigShow"
      group.public_key = "danamorris"
      production.public_key = "thetroupe"

      expect([ person, group, production ].map { |record| described_class.taken_by_another_kind?(record) }).to all(be true)
    end

    it "keeps each kind from saving an address another kind holds" do
      expect(person.update(public_key: "thebigshow")).to be false
      expect(person.errors[:public_key]).to include("has already been taken")
      expect(group.update(public_key: "danamorris")).to be false
      expect(production.update_public_key("thetroupe")).to be false
      expect(build(:person, public_key: "thetroupe")).not_to be_valid
      expect(build(:production, public_key: "danamorris")).not_to be_valid

      expect([ person, group, production ].map { |record| record.reload.public_key }).to eq(%w[danamorris thetroupe thebigshow])
    end

    # Two records that already share an address (none does in production)
    # can still save everything else.
    it "leaves a record that already shares an address able to save its other fields" do
      person.update_column(:public_key, "thebigshow")

      expect(person.reload.update(name: "Dana M. Morris")).to be true
      expect(production.update(tagline: "Back for a second season!")).to be true
    end
  end
end
