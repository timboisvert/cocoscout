# frozen_string_literal: true

# The venue someone chose or entered during their first setup, before it is
# one of their organization's locations: a shared venue from the list, or a
# new place's name and address. Nothing is saved until the step is.
class SetupVenue
  attr_reader :venue, :place

  # current: the location the setup already made, whose venue is theirs to
  # keep even when it isn't offered to anyone else (someone's home).
  def self.from(venue_id: nil, place: nil, current: nil)
    if venue_id.present?
      return new(venue: current.venue) if current&.venue_id.to_s == venue_id.to_s

      venue = Venue.shared.find_by(id: venue_id)
      return venue && new(venue: venue)
    end
    fields = place.to_h.stringify_keys.slice(*Venue::PLACE_FIELDS, "private_home")
    new(place: fields) if fields.values_at("name", "address1", "city", "state", "postal_code").all?(&:present?)
  end

  def self.of(location) = (new(venue: location.venue) if location&.venue)

  def initialize(venue: nil, place: nil)
    @venue = venue
    @place = place
  end

  def name = venue&.name || place["name"]
  def address = (venue || Venue.new(place.slice(*Venue::PLACE_FIELDS))).address_line
  def time_zone = TimeZones.named_for(venue ? venue.zone.tzinfo.name : StateTimeZone.for(place["state"]))

  # What a location is made from.
  def location_attributes = venue ? { venue: venue } : place.symbolize_keys

  # The form fields that bring it back.
  def fields = venue ? { "venue_id" => venue.id } : place.transform_keys { |key| "place[#{key}]" }

  def as_json(*)
    { name: name, address: address, time_zone: time_zone, time_zone_words: TimeZones.words(time_zone), fields: fields }
  end
end
