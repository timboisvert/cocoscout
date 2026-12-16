# frozen_string_literal: true

# Every location gets its shared venue, and the ones that are certainly one
# place become one (VenueConversion). Last of the three, since it reads the
# models; nothing here is undone by rolling back, only by Undo on each join.
class SharesTodaysLocations < ActiveRecord::Migration[8.1]
  def up
    [ Venue, Location, LocationSpace, Show, VenueRoom, VenueLookalike, VenueJoin ].each(&:reset_column_information)
    VenueConversion.new.call
  end

  def down; end
end
