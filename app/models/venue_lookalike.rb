# frozen_string_literal: true

# Two venues, or two rooms of one venue, that might be the same place. Found
# as places are added or corrected (VenueLookalikesJob); CocoScout is
# notified and a person answers: "same" joins them (VenueMerge,
# VenueRoomMerge), "different" is never asked again.
class VenueLookalike < ApplicationRecord
  KINDS = { "venue" => "Venue", "room" => "VenueRoom" }.freeze
  # Two similar names this close are asked about; farther apart they are two places.
  CLOSE_METERS = 400
  ONE_BLOCK_METERS = 200

  belongs_to :answered_by, class_name: "User", optional: true

  validates :kind, inclusion: { in: KINDS.keys }
  validates :answer, inclusion: { in: %w[same different] }, allow_nil: true

  scope :waiting, -> { where(answer: nil) }
  scope :about, ->(kind, id) { where(kind: kind, first_id: id).or(where(kind: kind, second_id: id)) }

  def self.record_class(kind) = KINDS.fetch(kind.to_s).constantize

  # Looks for what this venue or room might be the same as. Keeps the
  # answers given, drops a question that no longer stands (an address was
  # corrected), and returns the new ones.
  def self.look_for(record)
    kind = KINDS.key(record.class.name)
    found = record.is_a?(VenueRoom) ? rooms_like(record) : venues_like(record)
    about(kind, record.id).waiting.find_each do |known|
      known.destroy! unless found.key?(known.first_id == record.id ? known.second_id : known.first_id)
    end
    found.filter_map do |other_id, reason|
      first, second = [ record.id, other_id ].minmax
      pair = find_or_initialize_by(kind: kind, first_id: first, second_id: second)
      next if pair.persisted?

      pair.update!(reason: reason)
      pair
    end
  end

  # { the other venue's id => why }
  def self.venues_like(venue)
    return {} if venue.private_home? || venue.joined_into_id

    found = Venue.at_address(venue.street_key, city: venue.city, state: venue.state, postal_code: venue.postal_code)
                 .where.not(id: venue.id).to_h { |other| [ other.id, "Same address" ] }
    Venue.shared.where(state: venue.state).where.not(id: [ venue.id, *found.keys ]).find_each do |other|
      reason = reason_by_name(venue, other)
      found[other.id] = reason if reason
    end
    found
  end

  def self.reason_by_name(venue, other)
    pairs = venue.names.product(other.names)
    return nil unless pairs.any? { |one, two| VenueWords.similar_names?(one, two) }

    apart = meters_apart(venue, other)
    if apart && apart <= CLOSE_METERS
      apart <= ONE_BLOCK_METERS ? "Similar names, one block apart" : "Similar names, a few blocks apart"
    elsif venue.city.to_s.casecmp?(other.city.to_s) && pairs.any? { |one, two| VenueWords.same_name?(one, two) }
      "Same name, both in #{venue.city}"
    end
  end

  def self.rooms_like(room)
    return {} if room.joined_into_id

    VenueRoom.in_use.where(venue_id: room.venue_id).where.not(id: room.id)
             .select { |other| VenueWords.similar_rooms?(room.name, other.name) }.to_h { |other| [ other.id, "Similar rooms" ] }
  end

  def self.meters_apart(one, other)
    return nil unless one.geocoded? && other.geocoded?

    lat1, lng1, lat2, lng2 = [ one.lat, one.lng, other.lat, other.lng ].map { |degrees| degrees * Math::PI / 180 }
    a = (Math.sin((lat2 - lat1) / 2)**2) + (Math.cos(lat1) * Math.cos(lat2) * (Math.sin((lng2 - lng1) / 2)**2))
    6_371_000 * 2 * Math.asin(Math.sqrt(a))
  end

  def room? = kind == "room"
  def first = @first ||= self.class.record_class(kind).find_by(id: first_id)
  def second = @second ||= self.class.record_class(kind).find_by(id: second_id)

  def answer!(answer, by:)
    update!(answer: answer, answered_by: by, answered_at: Time.current)
  end
end
