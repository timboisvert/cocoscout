# frozen_string_literal: true

# Someone waiting for a course, by name and email: on a full run's waitlist
# (course_offering set), or on the course's next run list (course_offering
# nil), to hear when its next run opens. CourseWaitlist moves them along:
#
#   waiting    in line
#   offered    a spot is held for them until offer_expires_at
#   invited    told a run is open to them (no spot held)
#   claimed    they started registering in the held spot (course_registration)
#   registered they registered
#   missed     the offer ran out
#   removed    they left, or the organization took them off
class CourseWaitlistEntry < ApplicationRecord
  STATUSES = %w[waiting offered invited claimed registered missed removed].freeze
  LIVE_STATUSES = %w[waiting offered invited claimed].freeze

  belongs_to :organization
  belongs_to :production
  belongs_to :course_offering, optional: true
  belongs_to :course_registration, optional: true

  normalizes :email, with: ->(e) { e.to_s.strip.downcase.presence }
  normalizes :name, with: ->(n) { n.to_s.squish.presence }

  validates :name, presence: true, length: { maximum: 120 }
  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP }
  validates :status, inclusion: { in: STATUSES }
  validate :one_live_entry_per_line, if: -> { status.in?(LIVE_STATUSES) }

  before_validation { self.token ||= SecureRandom.urlsafe_base64(24) }
  before_validation { self.organization ||= production&.organization }
  before_create { self.position = (self.class.where(production_id: production_id, course_offering_id: course_offering_id).maximum(:position) || 0) + 1 if position.zero? }

  scope :live, -> { where(status: LIVE_STATUSES) }
  scope :in_line, -> { where(status: "waiting").order(:position, :id) }
  scope :next_run_list, -> { where(course_offering_id: nil) }
  # Offers that still hold a spot nobody has started registering in.
  scope :holding_a_spot, ->(at = Time.current) { where(status: "offered").where("course_waitlist_entries.offer_expires_at > ?", at) }

  def to_param = token
  def waiting? = status == "waiting"
  def offered? = status == "offered"
  def invited? = status == "invited"
  def live? = status.in?(LIVE_STATUSES)
  def first_name = name.to_s.split.first
  def offer_live?(at = Time.current) = offered? && offer_expires_at.present? && offer_expires_at > at

  def status_label
    case status
    when "waiting" then "Waiting"
    when "offered" then "Offered a spot until #{offer_expires_at&.strftime('%A, %B %-d at %-l:%M %p')}"
    when "invited" then "Notified that registration is open"
    when "claimed" then "Registering now"
    when "registered" then "Registered"
    when "missed" then "Missed the offer"
    else "Removed"
    end
  end

  private

  def one_live_entry_per_line
    others = self.class.live.where(production_id: production_id, course_offering_id: course_offering_id, email: email).where.not(id: id)
    errors.add(:email, course_offering_id ? "is already on this run's waitlist" : "is already on this course's next run list") if others.exists?
  end
end
