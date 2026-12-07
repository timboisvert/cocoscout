# frozen_string_literal: true

# One copy of an email: a follower's, or for The Scouting Report a user's.
# What Mailgun said happened to it, and whether it was opened and clicked
# (FollowerEmailTracking).
class FollowerEmailDelivery < ApplicationRecord
  STATUSES = %w[queued sent delivered bounced complained failed skipped].freeze

  belongs_to :follower_email
  belongs_to :follower, optional: true
  belongs_to :user, optional: true
  # The Scouting Report: the organization this person's copy was written for.
  belongs_to :organization, optional: true
  has_many :follower_email_clicks, dependent: :delete_all

  validates :status, inclusion: { in: STATUSES }

  scope :sent_since, ->(time) { where(sent_at: time..) }
  # Left the sender's hands: everything but a copy that never went.
  scope :went, -> { where(status: %w[sent delivered bounced complained]) }
  scope :opened, -> { where.not(opened_at: nil) }
  scope :clicked, -> { where.not(clicked_at: nil) }
end
