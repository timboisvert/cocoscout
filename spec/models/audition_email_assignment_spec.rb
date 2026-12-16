# frozen_string_literal: true

require "rails_helper"

RSpec.describe AuditionEmailAssignment, type: :model do
  describe "associations" do
    it "belongs to audition_cycle" do
      audition_cycle = create(:audition_cycle)
      person = create(:person)
      assignment = described_class.create!(audition_cycle: audition_cycle, assignable: person)
      expect(assignment.audition_cycle).to eq(audition_cycle)
    end

    it "belongs to assignable (polymorphic)" do
      audition_cycle = create(:audition_cycle)
      person = create(:person)
      assignment = described_class.create!(audition_cycle: audition_cycle, assignable: person)
      expect(assignment.assignable).to eq(person)
    end
  end

  describe "validations" do
    let(:audition_cycle) { create(:audition_cycle) }
    let(:person) { create(:person) }

    it "validates uniqueness of assignable_id scoped to audition_cycle and type" do
      described_class.create!(
        audition_cycle: audition_cycle,
        assignable: person
      )

      duplicate = described_class.new(
        audition_cycle: audition_cycle,
        assignable: person
      )

      expect(duplicate).not_to be_valid
    end
  end

  describe "#person" do
    let(:audition_cycle) { create(:audition_cycle) }

    context "when assignable is a Person" do
      let(:person) { create(:person) }
      let(:assignment) { described_class.new(audition_cycle: audition_cycle, assignable: person) }

      it "returns the person" do
        expect(assignment.person).to eq(person)
      end
    end
  end

  describe "#recipients" do
    let(:audition_cycle) { create(:audition_cycle) }

    context "when assignable is a Person" do
      let(:person) { create(:person) }
      let(:assignment) { described_class.new(audition_cycle: audition_cycle, assignable: person) }

      it "returns array with the person" do
        expect(assignment.recipients).to eq([ person ])
      end
    end
  end
end
