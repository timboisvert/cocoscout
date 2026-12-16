# frozen_string_literal: true

# "Same room": one name in a venue's list becomes another. Organizations
# using the one that goes see the kept name; each one's own shows, capacity,
# and seat charts for the room don't change. Always a person's answer, never
# automatic (Tim, 2026-12-16: "make it a human solution").
class VenueRoomMerge
  def initialize(gone, into:, by: nil)
    @gone = gone
    @kept = into
    @by = by
  end

  def call
    raise VenueMerge::Refused, "Choose two different rooms of one venue." if @gone == @kept || @gone.venue_id != @kept.venue_id
    raise VenueMerge::Refused, "One of these was already joined with another room." if @gone.joined_into_id || @kept.joined_into_id

    ActiveRecord::Base.transaction do
      moves = PlaceMoves.new
      @gone.location_spaces.each { |room| moves.fields(room, "name" => @kept.name, "venue_room_id" => @kept.id) }
      @gone.venue.outside_shows.where(room_name: @gone.name).find_each { |show| moves.fields(show, "room_name" => @kept.name) }
      moves.rows("venue_rooms", "joined_into_id", @gone.id, @kept.id)
      moves.fields(@gone, "joined_into_id" => @kept.id)
      VenueLookalike.about("room", @gone.id).waiting.delete_all
      VenueJoin.create!(kind: "room", kept_id: @kept.id, gone_id: @gone.id, moved: moves.log, joined_by: @by)
    end
  end
end
