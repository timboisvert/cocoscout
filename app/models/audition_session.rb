# frozen_string_literal: true

class AuditionSession < ApplicationRecord
  # A session moved reaches the calendars of everyone auditioning in it.
  include KeptOnPersonalCalendars

  def personal_calendar_whose = { audition_session_id: id }

  belongs_to :audition_cycle
  has_one :production, through: :audition_cycle
  has_many :auditions, dependent: :destroy
  has_many :audition_session_availabilities, dependent: :destroy
  belongs_to :location

  validates :start_at, presence: true
  validates :audition_cycle, presence: true
  validates :location, presence: true

  def display_name
    "#{audition_cycle.owner_name} - #{start_at.strftime('%-m/%-d/%Y %l:%M %p')}"
  end

  # ---- Open-signup slots ----
  # In open-signup mode each session is a bookable slot. maximum_auditionees is
  # the capacity (nil means unlimited).

  # size, not count: one query for a list that preloaded its sittings.
  def signups_count
    auditions.size
  end

  def capacity
    maximum_auditionees
  end

  # It has happened: its end is past, or, with no end time, an hour after
  # its start.
  def over?
    (end_at || (start_at && start_at + 1.hour))&.past? || false
  end

  def full?
    capacity.present? && signups_count >= capacity
  end

  # nil when there's no capacity limit; otherwise the number of open spots.
  def spots_remaining
    return nil if capacity.nil?

    [ capacity - signups_count, 0 ].max
  end
end
