# frozen_string_literal: true

require "rails_helper"

# A table on a seat chart is a record of its own (seat charts plan, step
# 3): the layout writes one for each table it places, and a chart drawn
# before the designer gets them without any seat moving.
RSpec.describe SeatTable, type: :model do
  let(:org) { create(:organization, :pro) }
  let(:location) { create(:location, organization: org) }
  let(:room) { location.default_room }
  let(:chart) { SeatChart.create!(organization: org, location_space: room, name: "Cabaret") }
  let(:section) do
    chart.sections.create!(name: "Tables", kind: "tables", position: 1, tables_per_row: 3).tap { |s| s.add_rows!(count: 4, per_row: 4, first_row: "T1") }
  end

  it "has a record for each table the layout places, where its top is drawn" do
    expect(section.tables.pluck(:label)).to contain_exactly("T1", "T2", "T3", "T4")
    expect(section.table_tops.map { |top| top.slice(:label, :cx, :cy, :width, :height, :shape) }).to eq(section.computed_table_tops)
    expect(section.tables.map(&:key).uniq.size).to eq(4)
  end

  it "moves with its section, and goes when its table does" do
    before = section.tables.find_by!(label: "T1").slice(:x, :y)
    section.move_to!(section.x + 40, section.y + 10)
    expect(section.tables.find_by!(label: "T1")).to have_attributes(x: before["x"] + 40, y: before["y"] + 10)

    section.resize!(count: 2, per_row: 4)
    expect(section.tables.reload.pluck(:label)).to contain_exactly("T1", "T2")
  end

  it "is carried over for a chart drawn before the designer, moving no seat" do
    places = section.seats.reload.map { |seat| [ seat.id, seat.x, seat.y, seat.best_rank ] }
    tops = section.table_tops.map { |top| top.except(:key) }
    SeatTable.where(seat_section_id: section.id).delete_all

    Ticketing::ChartCarryOver.run!
    Ticketing::ChartCarryOver.run!
    expect(section.reload.table_tops.map { |top| top.except(:key) }).to eq(tops)
    expect(section.seats.reload.map { |seat| [ seat.id, seat.x, seat.y, seat.best_rank ] }).to eq(places)
  end
end
