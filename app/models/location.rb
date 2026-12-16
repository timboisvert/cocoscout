# frozen_string_literal: true

# One organization's use of a place (Venue, shared by everyone there). Its
# name and address are the venue's, kept here as a copy that Venue keeps up to
# date; its rooms, notes, and seat charts are the organization's own, and
# nobody else sees them. Its access answers are its own to change, and others
# at the venue show them until they answer themselves (VenueAccessAnswers).
class Location < ApplicationRecord
  belongs_to :organization
  # Set before every save: a location entered by name and address finds the
  # venue that is already there, or adds it.
  belongs_to :venue, optional: true
  # This one and another of the same organization's turned out to be one place
  # (LocationMerge). Kept, out of every list, so the join can be undone.
  belongs_to :joined_into, class_name: "Location", optional: true
  has_many :joined_here, class_name: "Location", foreign_key: :joined_into_id, dependent: :destroy, inverse_of: :joined_into
  has_many :shows, dependent: :restrict_with_error
  has_many :audition_sessions, dependent: :restrict_with_error
  # Its rooms (LocationSpace; the interface says "rooms", advanced
  # ticketing plan §0). Every location has at least one, from the day it's
  # made; the first is the default.
  has_many :location_spaces, dependent: :destroy
  has_many :access_answers, as: :owner, dependent: :destroy

  # Accessibility (accessibility plan §1): the answers summed up.
  def access_profile = AccessProfile.for(self)
  # The access guide's own words (AccessProfile reads them).
  validates :access_guide_title, length: { maximum: 120 }
  validates :access_guide_intro, :access_guide_closing, length: { maximum: 1500 }
  alias_method :rooms, :location_spaces

  # A venue from the open mic pages can be without a street or a ZIP code; an
  # address someone enters can't.
  validates :name, :address1, :city, :state, :postal_code, presence: true, if: :place_entered?
  before_validation { @place_is_the_venues = false }
  before_validation :take_the_venues_place, if: -> { venue_id_changed? || (venue&.new_record? && new_record?) }
  before_save :find_its_venue, if: :place_entered?
  after_destroy :forget_a_place_nobody_uses
  after_update :rooms_follow_the_venue, if: :saved_change_to_venue_id?

  # Someone's home, when it is added by its address.
  attribute :private_home, :boolean, default: false

  # Archived (2026-11-11): a location the organization no longer uses. It
  # and its rooms leave the locations list and every picker for something
  # new, and nothing that already points at it changes: old shows, rentals,
  # contracts and public pages keep its name and address.
  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }
  scope :not_joined, -> { where(joined_into_id: nil) }
  # What a picker offers: the locations in use, plus whichever ones the
  # record being edited already points at, so saving an old show never
  # blanks its location.
  scope :pickable, ->(*keep_ids) { where(archived_at: nil).or(where(id: keep_ids.flatten.compact)) }

  # An archived location is never the default.
  before_save { self.default = false if archived? }
  # Ensure only one location is default per organization
  before_save :ensure_single_default
  after_create :set_as_default_if_only_location
  after_create :ensure_a_room

  # Whether its rooms are worth naming (Tim, 2026-11-18): every location
  # has a room now, and a location's only room says nothing its own name
  # doesn't. So a room is named, colored, and offered in a picker only where
  # there are two or more; a one-room location reads as the location alone.
  def several_rooms? = location_spaces.size > 1

  # The room a show lands in when none is picked.
  def default_room
    location_spaces.find_by(default: true) || location_spaces.order(:id).first
  end

  def upcoming_shows
    shows.where("date_and_time > ?", Time.current).order(:date_and_time)
  end

  def upcoming_audition_sessions
    audition_sessions.where("start_at > ?", Time.current).order(:start_at)
  end

  # Every location id named anywhere in a contract's draft data (booking
  # rules, staged bookings), for `pickable` to keep.
  def self.ids_named_in(data)
    case data
    when Hash then data.flat_map { |key, value| key.to_s == "location_id" ? [ value.presence&.to_i ] : ids_named_in(value) }.compact
    when Array then data.flat_map { |value| ids_named_in(value) }
    else []
    end
  end

  # An organization's own location where another's location is: the one it
  # has at that venue, or a new one. A venue is shared; someone's home isn't,
  # so there the organization gets a private place of its own.
  def self.at_the_same_venue(location, organization)
    place = location.slice(*Venue::PLACE_FIELDS)
    if location.venue && !location.home?
      organization.locations.active.order(:id).find_by(venue_id: location.venue_id) || organization.locations.create!(venue: location.venue)
    else
      organization.locations.active.order(:id).find_by(place.slice("name", "address1")) || organization.locations.create!(**place, private_home: location.home?)
    end
  end

  # The rooms the other location has and this one is missing, by name. A new
  # location's first room is the one every location is given.
  def copy_rooms_from(other)
    spare = location_spaces.find_by(name: LocationSpace::MAIN_ROOM) if previously_new_record?
    other.location_spaces.order(:id).each do |room|
      next if location_spaces.reload.any? { |mine| mine.name.casecmp?(room.name) }

      attributes = { name: room.name, description: room.description }
      spare ? spare.update!(attributes) : location_spaces.create!(attributes)
      spare = nil
    end
  end

  def archived?
    archived_at.present?
  end

  # The default passes to the organization's oldest other location in use.
  def archive!
    # with_lock reloads first, so a stale copy can't keep a default it was
    # handed since it was read.
    with_lock do
      next if archived?

      was_default = default?
      update!(archived_at: Time.current, default: false)
      organization.locations.active.order(:created_at).first&.update!(default: true) if was_default
    end
  end

  # Back in the list and the pickers; the default again only when the
  # organization has no other.
  def restore!
    with_lock do
      update!(archived_at: nil, default: !organization.locations.active.exists?(default: true)) if archived?
    end
  end

  def has_any_events?
    shows.exists? || audition_sessions.exists?
  end

  def full_address
    parts = [ name ]
    parts << address1 if address1.present?
    parts << address2 if address2.present?
    parts << "#{city}, #{state} #{postal_code}".strip if city.present? || state.present? || postal_code.present?
    parts.join(", ")
  end

  # Whether it is a home, its organization's to change and offered to nobody.
  # A checkbox left empty sends "", which is no.
  def private_home=(answer)
    super(ActiveModel::Type::Boolean.new.cast(answer) || false)
  end

  def home? = venue&.private_home? || false

  private

  # A name or address was typed, rather than a venue chosen.
  def place_entered?
    return true if venue_id.nil? && venue.nil?

    !@place_is_the_venues && Venue::PLACE_FIELDS.any? { |field| will_save_change_to_attribute?(field) }
  end

  def take_the_venues_place
    return if venue.nil?

    assign_attributes(venue.place_fields)
    @place_is_the_venues = true
  end

  # A place nobody else uses is corrected where it is; a shared one is never
  # changed from here, so a different name or address is a different venue.
  def find_its_venue
    place = slice(*Venue::PLACE_FIELDS).symbolize_keys
    if venue && (venue.private_home? || (venue.added_by_organization_id == organization_id && venue.only_used_by?(self)))
      venue.update!(place)
    else
      self.venue = (Venue.already_here(**place.except(:address2)) unless private_home) ||
                   Venue.create!(**place, private_home: private_home, added_by_organization: organization, venue_type: :theater)
    end
    assign_attributes(venue.place_fields)
  end

  # A home leaves with the location; so does a place only this organization
  # ever used.
  def forget_a_place_nobody_uses
    return unless venue && (venue.private_home? || venue.added_by_organization_id == organization_id) && venue.only_used_by?(self)

    VenueLookalike.about("venue", venue.id).delete_all
    venue.destroy!
  end

  # The rooms it uses are the rooms of the venue it is at now.
  def rooms_follow_the_venue = location_spaces.reload.each(&:find_its_shared_name!)

  def ensure_a_room
    location_spaces.create!(name: LocationSpace::MAIN_ROOM, default: true) if location_spaces.none?
  end

  def ensure_single_default
    return unless default?

    # Unset default for all other locations in the same organization
    Location.where(organization: organization).where.not(id: id).update_all(default: false)
  end

  def set_as_default_if_only_location
    return unless organization.locations.active.count == 1

    update_column(:default, true)
  end
end
