# frozen_string_literal: true

# Moves the locations from before venues were shared onto shared venues, once
# (the migration SharesTodaysLocations; safe to run again, since a location
# with a venue is passed over).
#
# Every location gets a venue. Those at one address under one name become one
# venue by themselves, each join kept for Undo; whatever is only similar waits
# for a person (VenueLookalike). Numbers, not names, say which are homes:
# this code is public.
class VenueConversion
  # Someone's home: private to its organization.
  HOMES = [ 12, 18 ].freeze
  # Entered as a place to mean "not known yet": its shows say so themselves now.
  TO_BE_ANNOUNCED = [ 14 ].freeze
  # The room each of these was using all along, which only its venue's own
  # calendar said (Tim, 2026-12-16).
  ROOMS = { 31 => "Mainstage" }.merge([ 17, 21, 25, 26, 27, 28, 30 ].index_with("Rouge Room")).freeze

  def call
    ActiveRecord::Base.transaction do
      Venue.find_each { |venue| venue.update_columns(street_key: VenueWords.street_key(venue.address1), timezone: venue.timezone || StateTimeZone.for(venue.state)) }
      set_aside_the_unannounced
      waiting = Location.where(venue_id: nil).where.not(id: TO_BE_ANNOUNCED).order(:id).to_a
      waiting.each { |location| give_a_venue(location) }
      waiting.each { |location| name_its_rooms(location) }
      join_the_certain
    end
    found = (Venue.in_use.order(:id).to_a + VenueRoom.in_use.order(:id).to_a).flat_map { |record| VenueLookalike.look_for(record) }
    SuperadminNotices.lookalikes_found(found) if found.any?
    found
  end

  private

  def set_aside_the_unannounced
    Location.where(id: TO_BE_ANNOUNCED, venue_id: nil).find_each do |location|
      location.shows.update_all(location_id: nil, location_space_id: nil, place_to_be_announced: true, updated_at: Time.current)
      location.reload
      still_named = (LocationMerge.columns - LocationMerge::OTHERWISE - LocationMerge::NOT_OURS).any? do |table, column|
        at = Arel::Table.new(table)
        Location.connection.select_value(at.project(Arel.star.count).where(at[column].eq(location.id))).to_i.positive?
      end
      still_named ? location.update_columns(archived_at: location.archived_at || Time.current) : location.destroy!
    end
  end

  def give_a_venue(location)
    venue = Venue.create!(**location.slice(*Venue::PLACE_FIELDS).symbolize_keys, venue_type: :theater,
                          private_home: HOMES.include?(location.id), added_by_organization: location.organization)
    location.update_columns(venue_id: venue.id)
  end

  def name_its_rooms(location)
    location.reload
    rooms = location.location_spaces.to_a
    name = ROOMS[location.id]
    rooms.first.update!(name: name) if name && rooms.one? && rooms.first.name == LocationSpace::MAIN_ROOM
    rooms.each(&:find_its_shared_name!)
  end

  def join_the_certain
    Venue.shared.where.not(street_key: nil).order(:id).to_a.each do |venue|
      next if venue.reload.joined_into_id

      alike = Venue.at_address(venue.street_key, city: venue.city, state: venue.state, postal_code: venue.postal_code).where.not(id: venue.id)
                   .select { |other| VenueWords.same_name?(venue.name, other.name) }
      next if alike.empty?

      kept, *gone = [ venue, *alike ].sort_by { |one| [ -shows_at(one), -one.mics.count, one.id ] }
      gone.each { |one| VenueMerge.new(one, into: kept.reload, automatic: true).call }
    end
  end

  def shows_at(venue) = Show.where(location_id: venue.locations.select(:id)).count
end
