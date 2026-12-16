# frozen_string_literal: true

# The name of a room at a shared venue, offered to the next organization that
# adds the venue. Only the name is shared: a room's capacity, seat charts, and
# everything else are each organization's own (LocationSpace). A name goes in
# the list when an organization enters it, and out of it when nobody uses it.
class VenueRoom < ApplicationRecord
  belongs_to :venue
  belongs_to :joined_into, class_name: "VenueRoom", optional: true
  has_many :location_spaces, dependent: :nullify

  validates :name, presence: true, length: { maximum: 80 }

  scope :in_use, -> { where(joined_into_id: nil) }
  scope :by_name, -> { order(Arel.sql("LOWER(venue_rooms.name)")) }

  # Renamed by CocoScout: every organization using it sees the new name.
  # So does a performer who listed a show in it.
  after_update(if: :saved_change_to_name?) do
    LocationSpace.where(venue_room_id: id).update_all(name: name, updated_at: Time.current)
    venue.outside_shows.where(room_name: name_before_last_save).update_all(room_name: name, updated_at: Time.current)
  end
  after_create_commit { VenueLookalikesJob.perform_later("room", id) }

  # The room of this name there, made if it's new. A different spelling of
  # the same words ("rouge room") is the same room; "Main Stage" beside
  # "Mainstage" is a new one, and a person is asked (VenueLookalike).
  def self.named(venue, name)
    key = VenueWords.room_key(name)
    found = venue.venue_rooms.find { |room| VenueWords.room_key(room.name) == key }
    found = found.joined_into while found&.joined_into
    found || venue.venue_rooms.create!(name: name.to_s.squish)
  end

  def organizations_count = location_spaces.joins(:location).distinct.count("locations.organization_id")
  def shows_count = Show.where(location_space_id: location_spaces.select(:id)).count

  def discard_if_unused
    return if joined_into_id || location_spaces.exists? || VenueRoom.exists?(joined_into_id: id)

    VenueLookalike.about("room", id).delete_all
    destroy!
  end
end
