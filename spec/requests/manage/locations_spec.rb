# frozen_string_literal: true

require "rails_helper"

# Adding a location chooses a shared venue or adds a new one; the location's
# own page keeps the venue apart from what is the organization's.
RSpec.describe "Locations", type: :request do
  let(:password) { "Password123!" }
  let(:owner) { create(:user, password: password) }
  let!(:org) { create(:organization, :pro, name: "Harbor Improv", owner: owner) }
  let!(:role) { create(:organization_role, :manager, user: owner, organization: org) }
  let(:production) { create(:production, organization: org) }
  let!(:venue) { Venue.create!(name: "Stars & Garters", address1: "3914 N Clark St", city: "Chicago", state: "IL", postal_code: "60613", neighborhood: "Lakeview") }
  let(:place) { { name: "The Annex", address1: "1 Side Street", city: "Chicago", state: "IL", postal_code: "60601" } }

  before { post handle_signin_path, params: { email_address: owner.email_address, password: password } }

  def answer = response.parsed_body

  it "finds a venue by its name, another name, or its street, and says when it's added already" do
    venue.update!(also_called: [ "Stars and Garters Theater" ])
    Venue.create!(name: "Marcus's apartment", address1: "9 Harbor St", city: "Chicago", state: "IL", postal_code: "60614", private_home: true)

    [ "stars and gar", "garters thea", "3914 n clark" ].each do |typed|
      get search_venues_path(q: typed, for: "organization")
      expect(answer["venues"].pluck("id")).to eq([ venue.id ]), typed
      expect(answer["venues"].first["location_id"]).to be_nil
    end
    get search_venues_path(q: "marcus")
    expect(answer["venues"]).to eq([])

    mine = org.locations.create!(venue: venue)
    get search_venues_path(q: "stars", for: "organization")
    expect(answer["venues"].first["location_id"]).to eq(mine.id)
    get search_venues_path(q: "stars", for: "performer")
    expect(answer["venues"].first["location_id"]).to be_nil
  end

  it "checks a new place's address: what is missing, a correction, and the venue already there" do
    post check_venue_path, params: { place: place.merge(address1: "", city: "") }
    expect(response).to have_http_status(:unprocessable_content)
    expect(answer["errors"]).to eq("address1" => "Enter the street address.", "city" => "Enter the city.")

    allow(AddressLookup).to receive(:standard).and_return({ address1: "3914 N Clark St", city: "Chicago", state: "IL", postal_code: "60613" })
    post check_venue_path, params: { place: place.merge(address1: "3914 north clark", postal_code: "60613") }
    expect(answer["corrected"]["line"]).to eq("3914 N Clark St, Chicago, IL 60613")
    expect(answer["entered"]).to eq("3914 north clark, Chicago, IL 60613")
    expect(answer["venues"].pluck("id")).to eq([ venue.id ])
  end

  it "looks someone's home up nowhere" do
    expect(AddressLookup).not_to receive(:standard)
    post check_venue_path, params: { place: place.merge(private_home: "1") }
    expect(answer).to eq("entered" => "1 Side Street, Chicago, IL 60601", "venues" => [])
  end

  it "adds a venue from the list with its rooms, notes, and the default" do
    create(:location, organization: org, default: true)
    post manage_locations_path, params: { venue_id: venue.id, rooms: [ "Mainstage", "", "Rouge Room" ], notes: "Load in through the alley.", default: "1" }

    location = org.locations.find_by!(venue: venue)
    expect(location).to have_attributes(name: "Stars & Garters", notes: "Load in through the alley.", default: true)
    expect(location.location_spaces.pluck(:name)).to contain_exactly("Mainstage", "Rouge Room")
    expect(answer["rooms"].pluck("name")).to eq([ "Mainstage", "Rouge Room" ])
    expect(venue.reload.room_names).to eq([ "Mainstage", "Rouge Room" ])

    # Added again, even after it was archived, it is the same location.
    location.archive!
    expect { post manage_locations_path, params: { venue_id: venue.id, rooms: [ "Studio" ] } }.not_to change { org.locations.count }
    expect(location.reload).not_to be_archived
    expect(location.location_spaces.pluck(:name)).to contain_exactly("Mainstage", "Rouge Room", "Studio")
  end

  it "adds a new place, which the next organization is offered, unless it is someone's home" do
    # As the window sends it, with the home checkbox left empty.
    post manage_locations_path, params: { place: place.merge(private_home: "", address2: "") }
    expect(answer["rooms"]).to eq([])
    get search_venues_path(q: "annex")
    expect(answer["venues"].size).to eq(1)

    post manage_locations_path, params: { place: place.merge(name: "Marcus's apartment", address1: "9 Harbor St", private_home: "1") }
    expect(org.locations.order(:id).last).to be_home
    get search_venues_path(q: "marcus")
    expect(answer["venues"]).to eq([])
  end

  it "never adds someone else's home by its number" do
    home = Venue.create!(name: "Marcus's apartment", address1: "9 Harbor St", city: "Chicago", state: "IL", postal_code: "60614", private_home: true)
    expect { post manage_locations_path, params: { venue_id: home.id } }.not_to change(Location, :count)
    expect(response).to have_http_status(:not_found)
  end

  it "shows the venue apart from what is the organization's, and changes only that" do
    location = org.locations.create!(venue: venue, notes: "Ring twice.")
    get manage_location_path(location)
    expect(response.body).to include("Shared by every organization that uses it", "Lakeview", "Only Harbor Improv sees and changes these.", "Request a correction", "Ring twice.")
    expect(response.body).not_to include("Edit this address")

    patch manage_location_path(location), params: { location: { name: "Our Place", notes: "Ring once." } }
    expect(location.reload).to have_attributes(name: "Stars & Garters", notes: "Ring once.")
    expect(venue.reload.name).to eq("Stars & Garters")
  end

  it "lets an organization correct a home itself" do
    location = org.locations.create!(**place, private_home: true)
    get manage_location_path(location)
    expect(response.body).to include("This is someone's home", "Edit this address")
    expect(response.body).not_to include("Request a correction")
    patch manage_location_path(location), params: { location: { address1: "2 Side Street" } }
    expect(location.reload.address1).to eq("2 Side Street")
    expect(location.venue.address1).to eq("2 Side Street")
  end

  it "sends a correction to CocoScout and changes nothing" do
    location = org.locations.create!(venue: venue)
    expect(SuperadminNotices).to receive(:venue_correction_requested)
    post request_correction_manage_location_path(location), params: { note: "The ZIP code is 60614." }
    expect(venue.venue_corrections.waiting.sole).to have_attributes(note: "The ZIP code is 60614.", organization: org, user: owner)
    expect(venue.reload.postal_code).to eq("60613")

    post request_correction_manage_location_path(location), params: { note: " " }
    expect(flash[:alert]).to eq("Enter what should be corrected.")
  end

  it "moves a location to another venue with its shows, but never onto one it already has" do
    location = org.locations.create!(**place)
    show = create(:show, production: production, location: location)
    post change_venue_manage_location_path(location), params: { venue_id: venue.id }
    expect(location.reload).to have_attributes(venue: venue, name: "Stars & Garters")
    expect(show.reload.location).to eq(location)

    other = org.locations.create!(**place.merge(name: "The Loft", address1: "77 High Street"))
    post change_venue_manage_location_path(other), params: { venue_id: venue.id }
    expect(answer.dig("errors", "base")).to eq("Stars & Garters is already one of your locations.")
    expect(other.reload.name).to eq("The Loft")
  end

  it "takes a show whose location is to be announced, and says so until there is one" do
    location = org.locations.create!(venue: venue)
    show = create(:show, production: production, location: location, date_and_time: 2.weeks.from_now)
    get edit_manage_production_show_path(production, show)
    expect(response.body).to include("To be announced", "At a location")

    patch manage_production_show_path(production, show), params: { show: { where: "announced", location_id: location.id } }
    expect(show.reload).to have_attributes(place_to_be_announced: true, location_id: nil, is_online: false)
    get manage_production_show_path(production, show)
    expect(response.body).to include("Location to be announced")

    patch manage_production_show_path(production, show), params: { show: { where: "location", location_id: location.id } }
    expect(show.reload).to have_attributes(place_to_be_announced: false, location: location)
  end

  it "makes one from the show wizard" do
    post manage_shows_wizard_save_location_path(production), params: { where: "announced", location_id: "" }
    expect(response).to redirect_to(manage_shows_wizard_details_path(production))
    post manage_shows_wizard_save_location_path(production), params: { where: "location", location_id: "" }
    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("To be announced")
  end
end
