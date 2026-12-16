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

  def title = show ? show.production.name : name
  def at = show ? show.date_and_time : starts_at

  # On the venue's own clock, whoever is reading.
  def local_time = at.in_time_zone(zone)

  def zone = show ? (ActiveSupport::TimeZone[show.production.organization.time_zone.to_s] || venue.zone) : venue.zone

  # Whether it is still going to happen, as far as CocoScout knows.
  def on? = show.nil? || !show.canceled?

  def tickets_site = tickets_url && TicketLink.recognize(tickets_url)&.dig(:name)

  private

  def tickets_are_at_a_web_address
    return if tickets_url.blank? || (tickets_url.length <= 500 && tickets_url.match?(%r{\Ahttps?://}i) && TicketLink.recognize(tickets_url))

    errors.add(:tickets_url, "Enter a whole web address, such as https://example.com/tickets.")
  end
end
