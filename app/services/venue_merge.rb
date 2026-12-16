# frozen_string_literal: true

# "Same place": one venue becomes another. Everyone at the one that goes is
# at the one kept, searching for either name finds it, and VenueJoin holds
# what moved, for Undo. Shows, tickets, and contracts point at an
# organization's location, not at the venue, so they don't move; the one
# exception is an organization that had both, whose two locations become one
# (LocationMerge).
#
#   VenueMerge.new(gone, into: kept, by: user).call   # raises VenueMerge::Refused
class VenueMerge
  class Refused < StandardError; end

  # What points at a venue and moves with it. A table added later that names
  # a venue refuses the merge until it is listed here or below.
  MOVES = [ %w[locations venue_id], %w[mics venue_id], %w[venue_corrections venue_id], %w[outside_shows venue_id] ].freeze
  # Handled on their own, or about the join itself.
  OTHERWISE = [ %w[venue_rooms venue_id], %w[venues joined_into_id] ].freeze
  # What the kept venue takes from the one that goes where it has nothing.
  FILLS = %w[address2 neighborhood postal_code timezone lat lng geocoded_at city_hub_id].freeze

  def initialize(gone, into:, by: nil, automatic: false)
    @gone = gone
    @kept = into
    @by = by
    @automatic = automatic
  end

  def call
    refuse "A venue can't be joined with itself." if @gone == @kept
    refuse "One of these was already joined with another venue." if @gone.joined_into_id || @kept.joined_into_id
    refuse "Someone's home is never joined with another place." if @gone.private_home? || @kept.private_home?

    ActiveRecord::Base.transaction do
      refuse_what_it_does_not_know
      @moves = PlaceMoves.new
      # Before the rooms move, so each room is asked about at its new venue.
      fill_in
      join_rooms
      join_locations_of_one_organization
      MOVES.each { |table, column| @moves.rows(table, column, @gone.id, @kept.id) }
      @moves.rows("venues", "joined_into_id", @gone.id, @kept.id)
      @moves.fields(@gone, "joined_into_id" => @kept.id)
      copy_the_place
      VenueLookalike.about("venue", @gone.id).waiting.delete_all
      @join = VenueJoin.create!(kind: "venue", kept_id: @kept.id, gone_id: @gone.id, moved: @moves.log, joined_by: @by, automatic: @automatic)
    end
    VenueLookalikesJob.perform_later("venue", @kept.id)
    @kept.venue_rooms.reload.select { |room| room.joined_into_id.nil? }.each { |room| VenueLookalikesJob.perform_later("room", room.id) }
    @join
  end

  # What a join would move, for the window that asks: { "Shows performers added" => 3 }.
  def preview
    both = @gone.locations.not_joined.joins(:organization).distinct.count(:organization_id)
    { "Organizations" => both, "Open mics" => @gone.mics.count, "Shows performers added" => OutsideShow.where(venue_id: @gone.id).count }.reject { |_, count| count.zero? }
  end

  # Every column in the database that points at a venue.
  def self.columns
    connection = ActiveRecord::Base.connection
    connection.tables.flat_map do |table|
      named = connection.columns(table).map(&:name).select { |name| name == "venue_id" || name.end_with?("_venue_id") }
      keyed = connection.foreign_keys(table).select { |key| key.to_table == "venues" }.map(&:column)
      (named | keyed).map { |column| [ table, column ] }
    end
  end

  private

  def refuse(why) = raise(Refused, why)

  def refuse_what_it_does_not_know
    unknown = self.class.columns - MOVES - OTHERWISE
    return if unknown.empty?

    refuse "A join doesn't know what to do with #{unknown.map { |table, _| table.humanize.downcase }.uniq.to_sentence}. Nothing was changed."
  end

  def fill_in
    values = FILLS.select { |field| @kept.read_attribute(field).blank? && @gone.read_attribute(field).present? }.index_with { |field| @gone.read_attribute(field) }
    values["venue_type"] = @gone.venue_type if @kept.other? && !@gone.other?
    values["accessibility"] = @gone.accessibility if @kept.accessibility.blank? && @gone.accessibility.present?
    @moves.fields(@kept, values)
    known = @kept.names.map(&:downcase)
    added = @gone.names.reject { |name| known.include?(name.downcase) }.uniq(&:downcase)
    @moves.log["names"] = added
    @kept.update_columns(also_called: @kept.also_called + added)
  end

  # A room with the same name is the same room; any other comes along, and a
  # person is asked about one that only looks like it.
  def join_rooms
    here = @kept.venue_rooms.reload.select { |room| room.joined_into_id.nil? }.index_by { |room| VenueWords.room_key(room.name) }
    @gone.venue_rooms.reload.each do |room|
      same = here[VenueWords.room_key(room.name)]
      if same && room.joined_into_id.nil?
        @moves.rows("location_spaces", "venue_room_id", room.id, same.id)
        @moves.rows("venue_rooms", "joined_into_id", room.id, same.id)
        @moves.fields(room, "joined_into_id" => same.id, "venue_id" => @kept.id)
      else
        @moves.fields(room, "venue_id" => @kept.id)
      end
    end
  end

  def join_locations_of_one_organization
    mine = @kept.locations.not_joined.group_by(&:organization_id)
    @gone.locations.not_joined.each do |location|
      others = mine[location.organization_id] or next
      keep, go = LocationMerge.order(location, others.first)
      LocationMerge.new(go, into: keep, moves: @moves).call
      mine[location.organization_id] = [ keep ]
    end
  end

  # Their copies of the name and address, which Undo puts back.
  def copy_the_place
    Location.where(venue_id: @kept.id).find_each { |location| @moves.fields(location, @kept.place_fields) }
  end
end
