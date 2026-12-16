# frozen_string_literal: true

require "rails_helper"

# A location is its organization's use of a shared venue.
RSpec.describe "Shared venues" do
  include ActiveJob::TestHelper

  let(:here) { { name: "Blue Room Theater", address1: "100 N Harbor St", city: "Evanston", state: "IL", postal_code: "60201" } }
  let(:organization) { create(:organization) }
  let(:other) { create(:organization) }

  def add(to, **changes) = to.locations.create!(**here, **changes)

  it "adds the venue of a location entered by its address, and finds it for the next organization" do
    mine = add(organization)
    theirs = add(other, name: "The Blue Room Theatre", address1: "100 North Harbor Street, Suite 4", postal_code: "60201-1234")

    expect(theirs.venue).to eq(mine.venue)
    expect(theirs.reload).to have_attributes(name: "Blue Room Theater", address1: "100 N Harbor St", postal_code: "60201")
    expect(mine.venue.added_by_organization).to eq(organization)
    expect(mine.venue.timezone).to eq("America/Chicago")
  end

  it "keeps two places at one address apart when their names differ" do
    expect(add(other, name: "Harbor Coffee").venue).not_to eq(add(organization).venue)
  end

  it "takes the name and address of the venue chosen, and follows its corrections" do
    venue = create(:venue, name: "Lantern Street", address1: nil, city: "Evanston", state: "IL", postal_code: nil)
    location = organization.locations.create!(venue: venue)
    expect(location).to have_attributes(name: "Lantern Street", address1: nil, city: "Evanston")
    location.update!(notes: "Load in through the alley")

    venue.update!(name: "Lantern Street Playhouse", address1: "48 Lantern St")
    expect(location.reload).to have_attributes(name: "Lantern Street Playhouse", address1: "48 Lantern St", notes: "Load in through the alley")
  end

  it "asks for a whole address when one is typed" do
    location = organization.locations.build(name: "Blue Room")
    expect(location).not_to be_valid
    expect(location.errors.attribute_names).to include(:address1, :city, :state, :postal_code)
  end

  it "never changes a shared venue from one organization's location" do
    mine = add(organization)
    theirs = add(other)
    theirs.update!(name: "Somewhere Else", address1: "9 Main St")

    expect(mine.reload.name).to eq("Blue Room Theater")
    expect(theirs.venue).not_to eq(mine.venue)
    expect(theirs.venue.name).to eq("Somewhere Else")
  end

  it "corrects a venue in place while only its own organization uses it" do
    mine = add(organization)
    venue = mine.venue
    mine.update!(address1: "102 N Harbor St")
    expect(venue.reload.address1).to eq("102 N Harbor St")
    expect(mine.reload.venue).to eq(venue)
  end

  it "keeps a home private: never found by anyone else, and its rooms never shared" do
    home = add(organization, private_home: true)
    home.location_spaces.first.update!(name: "Basement")
    theirs = add(other)

    expect(home.venue).to be_private_home
    expect(home.venue.venue_rooms).to be_empty
    expect(theirs.venue).not_to eq(home.venue)
    expect(Venue.shared).not_to include(home.venue)
    expect(VenueLookalike.venues_like(theirs.venue)).to be_empty
  end

  it "forgets a home, and a place nobody else used, with the location" do
    home = add(organization, private_home: true)
    home.destroy!
    expect(Venue.exists?(home.venue_id)).to be(false)

    mine = add(organization)
    theirs = add(other)
    mine.destroy!
    expect(theirs.venue.reload).to be_present
  end

  describe "rooms" do
    it "shares each room's name, but never Main room, and drops a name nobody uses" do
      mine = add(organization)
      expect(mine.venue.room_names).to be_empty

      room = mine.location_spaces.first
      room.update!(name: "Studio A")
      expect(mine.venue.reload.room_names).to eq([ "Studio A" ])

      theirs = add(other)
      theirs.location_spaces.first.update!(name: "studio a")
      expect(theirs.location_spaces.first.reload).to have_attributes(name: "Studio A", venue_room: room.reload.venue_room)

      theirs.location_spaces.first.update!(name: "Annex")
      expect(mine.venue.reload.room_names).to eq([ "Annex", "Studio A" ])
      theirs.location_spaces.first.update!(name: "Main room")
      expect(mine.venue.reload.room_names).to eq([ "Studio A" ])
    end
  end

  describe "a show" do
    it "can be at a place to be announced, until it has one" do
      production = create(:production, organization: organization)
      show = build(:show, production: production, location: nil)
      expect(show).not_to be_valid

      show.place_to_be_announced = true
      expect(show.save).to be(true)
      show.update!(location: add(organization))
      expect(show).not_to be_place_to_be_announced
    end
  end
end
