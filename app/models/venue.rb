# frozen_string_literal: true

# A real place, one record for everyone (shared venues, Tim 2026-12-16): the
# open mic pages, each organization's locations, and the shows performers add
# themselves. A `Location` is one organization's use of a venue and keeps what
# is that organization's own.
#
# Only CocoScout corrects a shared venue or joins two (Superadmin → Venues).
# An organization changes which venue its location is at, or requests a
# correction (VenueCorrection). Someone's home is the exception: it stays its
# organization's to change, and nobody else is ever offered it.
class Venue < ApplicationRecord
  belongs_to :city_hub, optional: true
  belongs_to :added_by_organization, class_name: "Organization", optional: true
  belongs_to :joined_into, class_name: "Venue", optional: true
  has_many :mics, dependent: :restrict_with_error
  has_many :locations, dependent: :restrict_with_error
  has_many :outside_shows, dependent: :restrict_with_error
  has_many :venue_rooms, dependent: :destroy
  has_many :venue_corrections, dependent: :destroy

  # The places there are: not one that was joined into another.
  scope :in_use, -> { where(joined_into_id: nil) }
  # The ones anybody may be offered.
  scope :shared, -> { in_use.where(private_home: false) }

  enum :venue_type, {
    other: 0,
    bar: 1,
    coffee_shop: 2,
    comedy_club: 3,
    basement: 4,
    theater: 5,
    online: 6
  }

  validates :name, presence: true, length: { maximum: 200 }
  validates :city, :state, :country, presence: true

  ADDRESS_FIELDS = %w[address1 address2 city state postal_code].freeze
  # What a location copies from its venue.
  PLACE_FIELDS = %w[name address1 address2 city state postal_code].freeze

  normalizes :name, :address1, :address2, :city, :state, :postal_code, with: ->(value) { value.to_s.squish.presence }

  before_save { self.street_key = VenueWords.street_key(address1) }
  before_save { self.timezone ||= StateTimeZone.for(state) }
  after_update :bring_locations_up_to_date
  # A new place, or one whose name, address, or map point changed, may be one
  # that is already here (VenueLookalike).
  after_commit(on: %i[create update]) do
    VenueLookalikesJob.perform_later("venue", id) if saved_changes.keys.intersect?(%w[name street_key city postal_code lat]) && !private_home?
  end

  # The venue this place already is: the same street address, and the same
  # name but for spelling. Anything less sure is a person's to say.
  def self.already_here(name:, address1:, city:, state:, postal_code:)
    key = VenueWords.street_key(address1) or return nil
    at_address(key, city: city, state: state, postal_code: postal_code)
      .detect { |venue| venue.names.any? { |known| VenueWords.same_name?(known, name) } }
  end

  # The shared venues at a street address, by its key.
  def self.at_address(key, city:, state:, postal_code: nil)
    return none if key.blank?

    zip = postal_code.to_s[0, 5].presence
    here = shared.where(street_key: key)
    same_city = here.where("LOWER(venues.city) = ? AND venues.state = ?", city.to_s.squish.downcase, state.to_s.squish)
    (zip ? same_city.or(here.where("LEFT(venues.postal_code, 5) = ?", zip)) : same_city).order(:id)
  end

  # Whether more than the open mic pages use it. If so it is CocoScout's to
  # correct, and a mic's owner requests a correction instead.
  def used_beyond_mics? = locations.exists? || outside_shows.exists?

  # Every name it goes by.
  def names = [ name, *also_called ]

  # Whether nothing but this location points at it, so changing it changes
  # it for nobody else.
  def only_used_by?(location)
    locations.where.not(id: location.id).none? && mics.none? && outside_shows.none? && Venue.where(joined_into_id: id).none?
  end

  # "3914 N Clark St, Chicago, IL 60613"
  def address_line
    [ address1, address2, city, [ state, postal_code ].compact_blank.join(" ") ].compact_blank.join(", ")
  end

  # "3914 N Clark St, Chicago"
  def short_address = [ address1, city ].compact_blank.join(", ")

  def place_fields = slice(*PLACE_FIELDS)

  # The rooms offered to an organization adding it.
  def room_names = private_home? ? [] : venue_rooms.select { |room| room.joined_into_id.nil? }.map(&:name).sort_by(&:downcase)

  def zone = ActiveSupport::TimeZone[timezone.to_s] || ActiveSupport::TimeZone[StateTimeZone.for(state)]

  # Whenever any address field changes, clear the prior geocode error so
  # the after_commit hook is willing to try again. Without this, one
  # failed lookup (e.g. "no_match" from an incomplete original import)
  # permanently blocks future attempts on the same venue.
  before_save :clear_geocode_state_on_address_change

  # On address change (or initial create with an address), enqueue a
  # geocoder job. No-op when we already have coordinates.
  after_commit :enqueue_geocode_if_needed, on: %i[create update]

  # Useful at render-time to print "Lincoln Square, Chicago, IL".
  def neighborhood_city
    [ neighborhood.presence, city ].compact.join(", ")
  end

  def full_address
    [ address1.presence, address2.presence, city, state, postal_code.presence ].compact.join(", ")
  end

  def geocoded?
    lat.present? && lng.present?
  end

  def needs_geocode?
    !geocoded? && geocode_error.blank? && address1.present? && !private_home?
  end

  private

  # Each organization's copy of the name and address.
  def bring_locations_up_to_date
    return unless saved_changes.keys.intersect?(PLACE_FIELDS)

    Location.where(venue_id: id).update_all(place_fields.merge("updated_at" => Time.current))
  end

  def clear_geocode_state_on_address_change
    return unless ADDRESS_FIELDS.any? { |f| changes.key?(f) }
    # Saved with its map point (the address was looked up first).
    return if lat.present? && changes.key?("lat")
    # Address changed — invalidate any stale lat/lng AND the prior error
    # so the next callback tries again with the new input.
    self.geocode_error = nil
    self.lat = nil
    self.lng = nil
    self.geocoded_at = nil
  end

  def enqueue_geocode_if_needed
    return unless needs_geocode?
    # Skip in test to avoid hitting the network from specs; production +
    # development still enqueue the job via Solid Queue.
    return if Rails.env.test?
    VenueGeocodeJob.perform_later(id)
  end
end
