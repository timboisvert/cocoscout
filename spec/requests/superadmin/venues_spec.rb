# frozen_string_literal: true

require "rails_helper"

# Superadmin, Venues: doubles are joined and undone, corrections answered,
# and each venue edited, by CocoScout alone.
RSpec.describe "Superadmin venues", type: :request do
  let(:password) { "Password123!" }
  let(:admin) { create(:user, email_address: User::SUPERADMIN_EMAILS.first, password: password) }

  def sign_in(user) = post(handle_signin_path, params: { email_address: user.email_address, password: password })
  def venue(name, **attributes) = Venue.create!({ name: name, address1: "851 W Belmont Ave", city: "Chicago", state: "IL", postal_code: "60657" }.merge(attributes))
  def using(place, name) = create(:organization, :pro, name: name).locations.create!(venue: place)

  let!(:annoyance) { venue("The Annoyance Theatre") }
  let!(:other) { venue("Belmont Cabaret") }
  let!(:location) { using(annoyance, "Harbor Improv") }
  let!(:pair) { VenueLookalike.create!(kind: "venue", first_id: annoyance.id, second_id: other.id, reason: "Same address") }

  it "is only for superadmins" do
    sign_in create(:user, password: password)
    get superadmin_venues_path
    expect(response).to redirect_to(my_dashboard_path)
    post answer_superadmin_venue_pair_path(pair), params: { answer: "same", keep: annoyance.id }
    expect(other.reload.joined_into_id).to be_nil
  end

  context "signed in" do
    before { sign_in admin }

    it "asks about a pair, with how much each is used and what would move" do
      get superadmin_venues_path
      expect(response.body).to include("Might be the same (1)", "Same address", "1 organization", "Not used", "Same place", "Different places", "Join these two?",
                                       "Moving to Belmont Cabaret", "Nothing uses Belmont Cabaret, so nothing moves.")
    end

    it "keeps two places apart for good" do
      post answer_superadmin_venue_pair_path(pair), params: { answer: "different" }
      expect(pair.reload.answer).to eq("different")
      VenueLookalike.look_for(other)
      expect(VenueLookalike.waiting).to be_empty
    end

    it "joins them, lists the join, and undoes it" do
      post answer_superadmin_venue_pair_path(pair), params: { answer: "same", keep: other.id }
      expect(location.reload).to have_attributes(venue: other, name: "Belmont Cabaret")

      get superadmin_venues_path(view: "joined")
      expect(response.body).to include("Also called The Annoyance Theatre. 1 location moved.", "Undo")
      # The one that was joined opens the one it's part of.
      get superadmin_venue_path(annoyance)
      expect(response).to redirect_to(superadmin_venue_path(other))

      post undo_superadmin_venue_join_path(VenueJoin.standing.sole)
      expect(location.reload).to have_attributes(venue: annoyance, name: "The Annoyance Theatre")
      expect(other.reload.also_called).to eq([])
      expect(VenueLookalike.waiting).to be_empty
    end

    it "undoes what was joined when venues became shared as one row" do
      third = venue("Annoyance")
      [ other, third ].each { |gone| VenueMerge.new(gone, into: annoyance.reload, automatic: true).call }
      get superadmin_venues_path(view: "joined")
      expect(response.body).to include("When venues became shared", "Also called Annoyance and Belmont Cabaret. 1 location from 1 organization.")
      expect(response.body.scan("data-join=").size).to eq(1)
      post undo_superadmin_venue_join_path(VenueJoin.standing.first)
      expect(Venue.where(joined_into_id: annoyance.id)).to be_empty
    end

    it "shows a venue with everyone who uses it, and edits it for all of them" do
      location.location_spaces.first.update!(name: "Main Stage")
      get superadmin_venue_path(annoyance)
      expect(response.body).to include("Harbor Improv", "Organization · 0 shows · 1 room", "Move to another venue", "Main Stage", "Everyone")

      room = annoyance.venue_rooms.sole
      patch superadmin_venue_path(annoyance), params: { venue: { name: "Annoyance Theatre", address1: "851 W Belmont Ave", city: "Chicago", state: "IL", postal_code: "60657", also_called: "The Annoyance\n\nthe annoyance", seen_by: "everyone" }, rooms: { room.id => "Mainstage" } }
      expect(annoyance.reload).to have_attributes(name: "Annoyance Theatre", also_called: [ "The Annoyance" ], private_home: false)
      expect(location.reload.name).to eq("Annoyance Theatre")
      expect(location.location_spaces.first.name).to eq("Mainstage")
    end

    it "won't hide a venue that others use" do
      using(annoyance, "Late Lineup")
      patch superadmin_venue_path(annoyance), params: { venue: { name: "X", seen_by: "organization" } }
      expect(annoyance.reload).to have_attributes(private_home: false, name: "The Annoyance Theatre")
      expect(flash[:alert]).to include("More than one organization")
    end

    it "joins with any other venue, and moves one organization without the rest" do
      elsewhere = venue("The Loft", address1: "77 High Street")
      get search_superadmin_venues_path(q: "loft", except: annoyance.id)
      expect(response.parsed_body["venues"].sole).to include("id" => elsewhere.id, "path" => superadmin_venue_path(annoyance, with: elsewhere.id))
      get superadmin_venue_path(annoyance, with: elsewhere.id)
      expect(response.body).to include("Join these two?")

      late = using(annoyance, "Late Lineup")
      post move_superadmin_venue_path(annoyance), params: { what: "location", item_id: late.id, to_id: elsewhere.id }
      expect(late.reload.name).to eq("The Loft")
      expect(location.reload.name).to eq("The Annoyance Theatre")

      post join_superadmin_venue_path(annoyance), params: { other_id: elsewhere.id, keep: elsewhere.id }
      expect(response).to redirect_to(superadmin_venue_path(elsewhere))
      expect(location.reload.name).to eq("The Loft")
    end

    it "answers corrections" do
      correction = annoyance.venue_corrections.create!(note: "The ZIP code is wrong.", organization: location.organization)
      get superadmin_venues_path(view: "corrections")
      expect(response.body).to include("Corrections (1)", "The ZIP code is wrong.", "Harbor Improv")
      post done_superadmin_venue_correction_path(correction)
      expect(correction.reload.answered_by).to eq(admin)
    end

    it "lists every venue, and finds one by another name" do
      annoyance.update!(also_called: [ "Annoyance Chicago" ])
      get superadmin_venues_path(view: "all", search: "annoyance chi")
      expect(response.body).to include("The Annoyance Theatre")
      expect(response.body).not_to include("Belmont Cabaret")
    end

    it "asks about rooms by name, and joins them" do
      rooms = [ "Mainstage", "Main Stage" ].map.with_index { |name, i| using(annoyance, "Org #{i}").tap { |one| one.location_spaces.first.update!(name: name) } }
      rooms_pair = VenueLookalike.look_for(annoyance.venue_rooms.order(:id).last).sole
      get superadmin_venues_path
      expect(response.body).to include("Similar rooms", "at The Annoyance Theatre", "Join these two rooms?", "Same room")
      post answer_superadmin_venue_pair_path(rooms_pair), params: { answer: "same", keep: rooms_pair.first_id }
      expect(rooms.map { |one| one.location_spaces.first.name }.uniq).to eq([ "Mainstage" ])
    end
  end
end
