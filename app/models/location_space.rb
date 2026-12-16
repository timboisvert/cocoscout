# frozen_string_literal: true

# A room in a location (the interface says "room"; the model keeps its
# name). Rooms are on every plan: shows, rentals, classes and auditions use
# them, and Ticketing (Pro) reads them without the room ever reading
# Ticketing back (advanced ticketing plan §0). `capacity` is "most people
# allowed", a fact about the room, which Ticketing uses as a general
# admission cap when a production sets no counts.
class LocationSpace < ApplicationRecord
  belongs_to :location
  # Its name in the venue's shared list of rooms (VenueRoom): none for "Main
  # room", which CocoScout makes by itself, or for a room in someone's home.
  belongs_to :venue_room, optional: true
  before_save :find_its_shared_name, if: -> { name_changed? || location_id_changed? }
  after_commit { @unused_names&.each(&:discard_if_unused); @unused_names = nil }

  MAIN_ROOM = "Main room"

  has_many :space_rentals, dependent: :restrict_with_error
  has_many :shows, dependent: :nullify
  has_many :ticket_sets, dependent: :nullify
  has_many :access_answers, as: :owner, dependent: :destroy

  # Room-only accessibility facts (accessibility plan §1).
  STAGE_ACCESS = %w[ramp lift floor_level steps_only].freeze
  STAGE_ACCESS_LABELS = { "ramp" => "Ramp to the stage", "lift" => "Lift to the stage", "floor_level" => "Stage at floor level", "steps_only" => "Steps only" }.freeze
  validates :stage_access, inclusion: { in: STAGE_ACCESS }, allow_blank: true
  validates :wheelchair_spaces, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true

  def access_profile = AccessProfile.for(self)
  # The access guide's own words (AccessProfile reads them).
  validates :access_guide_title, length: { maximum: 120 }
  validates :access_guide_intro, :access_guide_closing, length: { maximum: 1500 }
  def stage_access_label = stage_access.present? ? STAGE_ACCESS_LABELS.fetch(stage_access) : nil

  validates :name, presence: true, length: { maximum: 80 }
  validates :capacity, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true

  # Ensure only one default space per location
  before_save :ensure_single_default
  after_create :set_as_default_if_only_space
  after_destroy { (@unused_names ||= []) << venue_room if venue_room }

  scope :by_name, -> { order(:name) }

  def display_name
    "#{location.name} - #{name}"
  end

  # A location's only room is never named (Location#several_rooms?).
  def worth_naming? = location.several_rooms?

  # What to call it alone: its own name, or the location's for its only room.
  def known_as = worth_naming? ? name : location.name

  # "Riverside Hall · Studio B", or just "Riverside Hall" for its only room.
  def place_name = worth_naming? ? "#{location.name} · #{name}" : location.name

  # What's coming up in this room: shows, rehearsals, classes, every kind of
  # event on the calendar, soonest first.
  def upcoming_shows(limit: 20)
    shows.where(canceled: false).where("date_and_time >= ?", Time.current).includes(:production).order(:date_and_time).limit(limit)
  end

  def next_show
    upcoming_shows(limit: 1).first
  end

  # Its location is at another venue now, or the venue's rooms changed.
  def find_its_shared_name!
    find_its_shared_name
    save! if changed?
  end

  # The one room can't be deleted; neither can one with bookings or shows.
  def deletable?
    space_rentals.none? && shows.none? && location.location_spaces.where.not(id: id).exists?
  end

  private

  def find_its_shared_name
    was = venue_room
    venue = location&.venue
    self.venue_room = (VenueRoom.named(venue, name) if venue && !venue.private_home? && name.present? && !name.casecmp?(MAIN_ROOM))
    self.name = venue_room.name if venue_room
    (@unused_names ||= []) << was if was && was != venue_room
  end

  def ensure_single_default
    return unless default?

    LocationSpace.where(location: location).where.not(id: id).update_all(default: false)
  end

  def set_as_default_if_only_space
    return unless location.location_spaces.count == 1

    update_column(:default, true)
  end
end
