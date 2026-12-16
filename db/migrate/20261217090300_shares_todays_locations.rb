# frozen_string_literal: true

# Every location gets its shared venue, and the ones that are certainly one
# place become one (VenueConversion). It runs after every other migration of
# its release: joining two locations moves the rows of every table that names
# one, so it needs the tables added later too (the first setup's stopped it,
# in the rehearsal of 2026-12-16). Nothing here is undone by rolling back,
# only by Undo on each join.
class SharesTodaysLocations < ActiveRecord::Migration[8.1]
  def up
    [ Venue, Location, LocationSpace, Show, VenueRoom, VenueLookalike, VenueJoin ].each(&:reset_column_information)
    VenueConversion.new.call
  end

  def down; end
end
