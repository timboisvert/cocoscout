# frozen_string_literal: true

require "rails_helper"

# Today's layouts are pinned (spec/support/seat_layout_golden.rb): the
# Ruby maths still gives exactly what the file says, and ranking a section
# without laying it out gives the same ranks.
RSpec.describe "Seat layouts, pinned", type: :model do
  it "lays every case out as the golden file says" do
    computed = JSON.parse(SeatLayoutGolden.compute.to_json)
    File.write(SeatLayoutGolden::PATH, JSON.generate(computed)) if ENV["REGENERATE_SEAT_GOLDEN"]
    golden = JSON.parse(File.read(SeatLayoutGolden::PATH))

    expect(computed.keys).to eq(golden.keys)
    computed.each do |kind, cases|
      expect(cases.size).to eq(golden[kind].size)
      cases.zip(golden[kind]).each { |mine, theirs| expect(mine).to eq(theirs) }
    end
  end

  it "ranks a section's seats as laying it out does" do
    SeatLayoutGolden.compute.values.flatten.each do |layout|
      expect(layout["ranks"]).to match_array(layout["places"].map { |r, i, _, _, rank| [ r, i, rank ] })
    end
  end
end
