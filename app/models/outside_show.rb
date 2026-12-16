# frozen_string_literal: true

# A show a performer is in that nobody cast them in on CocoScout: they add it
# themselves, at a shared venue, and it is on their public profile and their
# "My shows this month" post right away (Tim, 2026-12-16). One record per
# show, so the next performer in it says "I'm in this one" instead of adding
# it again; nobody is ever listed in a show by someone else.
#
# When the show is an organization's date on CocoScout, its name, time, and
# place are that date's, now and as they change.
class OutsideShow < ApplicationRecord
  # Two shows at a venue this close together might be one show.
  MIGHT_BE_THE_SAME = 2.hours
  MOST_AT_A_TIME = 100

  belongs_to :venue
  belongs_to :show, optional: true
  belongs_to :added_by_person, class_name: "Person", optional: true
  has_many :outside_show_people, dependent: :delete_all
  has_many :people, through: :outside_show_people

  normalizes :name, :room_name, with: ->(value) { value.to_s.squish.presence }
  normalizes :tickets_url, with: ->(value) { value.to_s.strip.presence&.then { |url| url.match?(%r{\A[a-z][a-z0-9+.-]*:}i) ? url : "https://#{url}" } }

  validates :name, presence: { message: "Enter the name of the show." }, length: { maximum: 120, message: "Enter a shorter name." }
  validates :room_name, length: { maximum: 80, message: "Enter a shorter room name." }
  validates :starts_at, presence: { message: "Enter the date and time." }
  validates :venue, presence: { message: "Choose the venue." }
  validate :tickets_are_at_a_web_address

  # Someone's home, added for a show, goes when nothing is there any more.
  after_destroy { self.class.forget_a_home(venue_id) }

  def self.forget_a_home(venue_id)
    venue = Venue.find_by(id: venue_id, private_home: true)
    venue.destroy! if venue && venue.outside_shows.none? && venue.locations.none? && venue.mics.none?
  end

  # An organization's date that anyone can see is one a performer can say
  # they are in. A course's dates are its classes.
  def self.public_date?(show) = !show.canceled? && !show.production.type_course? && show.public_profile_visible?

  # An organization's clock.
  def self.zone_of(show) = ActiveSupport::TimeZone[show.production.organization.time_zone.to_s] || Time.zone

  def title = show ? show.production.name : name
  def at = show ? show.date_and_time : starts_at

  # On the venue's own clock, whoever is reading.
  def local_time = at.in_time_zone(zone)

  def zone = show ? self.class.zone_of(show) : venue.zone

  # Whether it is still happening, and an organization's own date is still
  # one that anyone can see.
  def on? = show.nil? || self.class.public_date?(show)

  # "The Annoyance Theatre, Chicago", and the room when they gave one. Never
  # the street: it may be a home.
  def place = [ [ venue.name, venue.city ].compact.uniq.join(", "), room_name ].compact.join(" · ")

  # One performer's to change: their own words, and nobody else in it.
  def theirs_to_change?(person) = show_id.nil? && added_by_person_id == person.id && outside_show_people.all? { |one| one.person_id == person.id }

  private

  def tickets_are_at_a_web_address
    return if tickets_url.blank? || (tickets_url.length <= 500 && tickets_url.match?(%r{\Ahttps?://}i) && TicketLink.recognize(tickets_url))

    errors.add(:tickets_url, "Enter a whole web address, such as https://example.com/tickets.")
  end
end
