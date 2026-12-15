# frozen_string_literal: true

# Whether a performer's public profile is open to everyone, and why not.
#
# Most people have an account and nothing on their profile but a name, often
# the front of an email address ("jreed1002"). That is not a profile anyone
# should land on, so it stays closed until there is more on it than the name
# (Tim, 2026-12-15), and opens by itself the moment there is. Nothing is
# saved: the answer is read from the profile each time, so it can't be out of
# date. The address is theirs either way.
#
# The performer's own switch comes first: turned off is off.
class PublicProfile
  attr_reader :person

  def initialize(person)
    @person = person
  end

  def open? = switched_on? && servable? && more_than_a_name?

  # Switched on, and closed only because there is nothing on it yet.
  def waiting? = switched_on? && servable? && !more_than_a_name?

  def switched_on? = person.public_profile_enabled?

  # Anything a visitor would see besides the name, with each section's own
  # switch respected. The cheapest questions are asked first.
  def more_than_a_name?
    return @more_than_a_name if defined?(@more_than_a_name)

    @more_than_a_name = words? || contact_button? || files? || sections? || ProfileComingDates.new(person).any?
  end

  # Whether the Contact button is on the page: it opens a short form, and the
  # person's email address and phone number are never shown (Tim, 2026-12-15).
  # Their own switch, the one that used to show the two.
  def contact? = open? && contact_button?

  private

  def contact_button? = !person.hide_contact_info && person.email.present?

  def servable? = person.public_page_key.present?

  def words?
    person.headline_line.present? || [ person.pronouns, person.union_status, person.representation ].any?(&:present?) ||
      (person.bio_visible? && person.bio.to_s.strip.present?)
  end

  def files?
    (person.headshot&.attached? || false) ||
      (person.headshots_visible? && kept(person.profile_headshots).any? { |photo| photo.image.attached? }) ||
      (person.resumes_visible? && kept(person.profile_resumes).any? { |file| file.file.attached? })
  end

  def sections?
    (person.social_media_visible? && kept(person.socials).any?) ||
      (person.videos_visible? && kept(person.profile_videos).any? { |video| video.playable? || video.safe_url }) ||
      (person.profile_skills_visible? && kept(person.profile_skills).any?) ||
      (person.training_credits_visible? && kept(person.training_credits).any?) ||
      (person.performance_credits_visible? && kept(person.performance_credits).any?)
  end

  # What is saved: My profile's own forms hold an empty one of each, ready to
  # be filled in, and those are nothing yet.
  def kept(list) = list.select(&:persisted?)
end
