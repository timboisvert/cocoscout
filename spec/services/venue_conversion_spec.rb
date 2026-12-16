# frozen_string_literal: true

require "rails_helper"

# The one-time pass that made today's locations share venues (the migration
# SharesTodaysLocations): every location gets a venue, the same place in
# several organizations becomes one, and nothing an organization's shows
# point at changes.
RSpec.describe VenueConversion do
  def location(name, address: "3914 N Clark St", zip: "60613", organization: create(:organization, :pro))
    create(:location, organization: organization, name: name, address1: address, address2: nil, city: "Chicago", state: "IL", postal_code: zip)
  end

  # As it was before: locations that name no venue.
  def before_venues
    LocationSpace.update_all(venue_room_id: nil)
    Location.update_all(venue_id: nil)
    VenueLookalike.delete_all
    VenueRoom.delete_all
    Venue.where(id: Venue.where.missing(:mics).select(:id)).delete_all
  end

  it "makes one venue of the same place in several organizations, and keeps every show where it was" do
    first = location("Stars & Garters")
    second = location("Stars and Garters", address: "3914 North Clark Street")
    elsewhere = location("The Loft", address: "77 High St")
    show = create(:show, production: create(:production, organization: second.organization), location: second)
    mic_venue = create(:venue, name: "Stars & Garters", address1: "3914 N Clark St", city: "Chicago", state: "IL", postal_code: "60613")
    mic = create(:mic, venue: mic_venue)
    before_venues

    described_class.new.call

    [ first, second, elsewhere ].each(&:reload)
    expect(first.venue).to eq(second.venue)
    expect(mic.reload.venue).to eq(first.venue)
    expect(elsewhere.venue).not_to eq(first.venue)
    expect(show.reload.location).to eq(second)
    expect(first.venue.names.uniq).to contain_exactly("Stars & Garters", "Stars and Garters").or contain_exactly("Stars & Garters")
    expect(Location.where(venue_id: nil)).to be_empty
  end

  it "does nothing the second time" do
    location("Stars & Garters")
    before_venues
    described_class.new.call
    expect { described_class.new.call }.not_to change { [ Venue.count, VenueJoin.count, Location.pluck(:id, :venue_id).sort ] }
  end
end
