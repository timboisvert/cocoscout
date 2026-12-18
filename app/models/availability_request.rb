# frozen_string_literal: true

# The production team requested availability: these dates, these people,
# an answer by this day (Tim, 2026-12-18; it replaced sending a
# questionnaire). The answers themselves are ShowAvailability rows, where
# performers have always given them on My Tasks.
class AvailabilityRequest < ApplicationRecord
  belongs_to :organization
  belongs_to :production
  belongs_to :requested_by, class_name: "User", optional: true

  validates :reply_by, presence: true
  validate { errors.add(:base, "Choose at least one date.") if show_ids.blank? }
  validate { errors.add(:base, "Everyone has already answered these dates.") if person_ids.blank? }

  scope :newest_first, -> { order(created_at: :desc) }

  # The latest request for a production that still has a date ahead.
  def self.current_for(production)
    where(production: production).newest_first.limit(5).detect { |one| one.coming_shows.any? }
  end

  # The requests still waiting on this person, for My Tasks.
  def self.waiting_on(person_ids)
    ids = Array(person_ids).map(&:to_i)
    return [] if ids.empty?

    where("created_at > ?", 6.months.ago).newest_first.includes(:production, :organization).select do |one|
      (one.person_ids & ids).any? && one.waiting_people.any? { |person| ids.include?(person.id) }
    end.uniq(&:production_id)
  end

  def shows = Show.where(id: show_ids).order(:date_and_time)
  def coming_shows = @coming_shows ||= shows.where(canceled: false).where("date_and_time >= ?", Time.current).to_a
  def people = @people ||= Person.where(id: person_ids).order(:name).to_a

  # Who has not answered every date of it that is still ahead.
  def waiting_people
    @waiting_people ||= begin
      dates = coming_shows.map(&:id)
      answered = ShowAvailability.where(show_id: dates, available_entity_type: "Person", available_entity_id: person_ids)
                                 .where.not(status: :unset).group(:available_entity_id).count
      people.reject { |person| answered[person.id].to_i >= dates.size }
    end
  end

  def answered_count = people.size - waiting_people.size
  def reminded_today? = reminded_at.present? && reminded_at > 20.hours.ago
end
