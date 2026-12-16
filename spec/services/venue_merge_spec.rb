# frozen_string_literal: true

require "rails_helper"

# "Same place": one venue becomes another, and Undo puts it all back.
RSpec.describe VenueMerge do
  let(:tim) { create(:user) }
  let(:harbor) { create(:organization, name: "Harbor Improv") }
  let(:lantern) { create(:organization, name: "Lantern Players") }
  let(:kept) { create(:venue, name: "The Annoyance Theatre", address1: "851 W Belmont Ave", city: "Chicago", state: "IL", postal_code: "60657") }
  let(:gone) { create(:venue, name: "Annoyance Chicago", address1: "851 W Belmont", city: "Chicago", state: "IL", postal_code: "60657", neighborhood: "Lakeview") }

  def show_at(location, **more)
    production = location.organization.productions.first || create(:production, organization: location.organization)
    create(:show, production: production, location: location, **more)
  end

  def everything
    [ Location, LocationSpace, Show, VenueRoom, Venue, Contract, Mic ].to_h do |model|
      [ model.name, model.unscoped.order(:id).map { |record| record.attributes.except("updated_at") } ]
    end
  end

  it "moves what is at one venue to the other, is found by either name, and undoes exactly" do
    mine = harbor.locations.create!(venue: kept)
    mine.location_spaces.first.update!(name: "Mainstage")
    theirs = lantern.locations.create!(venue: gone)
    theirs.location_spaces.first.update!(name: "Mainstage")
    theirs.location_spaces.create!(name: "Small Theater")
    mic = create(:mic, venue: gone)
    show = show_at(theirs)
    before = everything

    join = described_class.new(gone, into: kept, by: tim).call

    expect(theirs.reload).to have_attributes(venue: kept, name: "The Annoyance Theatre", address1: "851 W Belmont Ave")
    expect(show.reload.location).to eq(theirs)
    expect(mic.reload.venue).to eq(kept)
    expect(kept.reload).to have_attributes(also_called: [ "Annoyance Chicago" ], neighborhood: "Lakeview", room_names: [ "Mainstage", "Small Theater" ])
    expect(theirs.location_spaces.find_by(name: "Mainstage").venue_room).to eq(mine.location_spaces.first.reload.venue_room)
    expect(Venue.in_use).not_to include(gone)
    expect(join).to have_attributes(joined_by: tim, automatic: false)

    join.undo!(by: tim)
    expect(everything).to eq(before)
    expect(join.reload.undone_by).to eq(tim)
  end

  it "makes one location of an organization's two, with its rooms, shows, and contracts, and undoes exactly" do
    one = harbor.locations.create!(venue: kept, default: true, notes: "Ask for the key")
    one.location_spaces.first.update!(name: "Mainstage")
    two = harbor.locations.create!(venue: gone, notes: "Park in back")
    two.location_spaces.first.update!(name: "Mainstage")
    studio = two.location_spaces.create!(name: "Studio")
    2.times { |day| show_at(one, date_and_time: day.days.from_now) }
    on_main = show_at(two, location_space: two.location_spaces.find_by(name: "Mainstage"))
    in_studio = show_at(two, location_space: studio)
    contract = create(:contract, organization: harbor,
                                 draft_data: { "bookings" => [ { "location_id" => two.id.to_s, "space_id" => studio.id }, { "location_id" => one.id } ] })
    role = create(:house_role, organization: harbor, location: two) if FactoryBot.factories.registered?(:house_role)
    before = everything

    join = described_class.new(gone, into: kept).call

    expect(harbor.locations.reload.to_a).to eq([ one ])
    expect(on_main.reload).to have_attributes(location: one, location_space: one.location_spaces.find_by(name: "Mainstage"))
    expect(in_studio.reload).to have_attributes(location: one, location_space: studio)
    expect(one.reload).to have_attributes(default: true, notes: "Ask for the key\n\nPark in back")
    expect(contract.reload.draft_data["bookings"]).to eq([ { "location_id" => one.id.to_s, "space_id" => studio.id }, { "location_id" => one.id } ])
    expect(role.reload.location).to eq(one) if role

    join.undo!
    expect(everything).to eq(before)
  end

  it "joins several into one, undone in any order" do
    third = create(:venue, name: "Annoyance", address1: "851 W Belmont Ave", city: "Chicago", state: "IL")
    first_join = described_class.new(gone, into: kept).call
    described_class.new(third, into: kept.reload).call
    first_join.undo!
    expect(kept.reload.also_called).to eq([ "Annoyance" ])
    expect(gone.reload.joined_into).to be_nil
    expect(third.reload.joined_into).to eq(kept)
  end

  it "refuses to undo a join into a venue that was itself joined into another since" do
    first_join = described_class.new(gone, into: kept).call
    described_class.new(kept.reload, into: create(:venue)).call
    expect { first_join.reload.undo! }.to raise_error(VenueMerge::Refused, /Undo the later join first/)
  end

  it "never joins someone's home" do
    gone.update!(private_home: true)
    expect { described_class.new(gone, into: kept).call }.to raise_error(VenueMerge::Refused, /home/)
  end

  # Read from the database's own columns, so a table added later can't be forgotten.
  it "knows every column that names a venue, a location, or a room" do
    expect(described_class.columns - described_class::MOVES - described_class::OTHERWISE).to be_empty
    expect(LocationMerge.columns - LocationMerge::MOVES - LocationMerge::OTHERWISE - LocationMerge::NOT_OURS).to be_empty
    expect(LocationMerge.columns("location_space", "location_spaces") - LocationMerge::ROOM_MOVES - LocationMerge::ROOM_KEEPS).to be_empty
  end

  describe VenueRoomMerge do
    it "gives one name to two rooms, and undoes it" do
      one = harbor.locations.create!(venue: kept).location_spaces.first.tap { |room| room.update!(name: "Mainstage") }
      two = lantern.locations.create!(venue: kept).location_spaces.first.tap { |room| room.update!(name: "Main Stage", capacity: 80) }
      pair = VenueLookalike.look_for(two.venue_room).sole
      expect(pair.reason).to eq("Similar rooms")

      join = described_class.new(two.venue_room, into: one.venue_room, by: tim).call
      expect(two.reload).to have_attributes(name: "Mainstage", capacity: 80, venue_room: one.venue_room)
      expect(kept.reload.room_names).to eq([ "Mainstage" ])

      join.undo!
      expect(two.reload.name).to eq("Main Stage")
      expect(kept.reload.room_names).to eq([ "Main Stage", "Mainstage" ])
    end
  end
end
