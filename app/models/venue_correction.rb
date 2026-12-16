# frozen_string_literal: true

# Someone says a shared venue's name or address is wrong. It comes to
# CocoScout (Superadmin → Venues), the only one who changes a shared venue.
class VenueCorrection < ApplicationRecord
  belongs_to :venue
  belongs_to :organization, optional: true
  belongs_to :user, optional: true
  belongs_to :answered_by, class_name: "User", optional: true

  normalizes :note, with: ->(value) { value.to_s.strip }
  validates :note, presence: { message: "Enter what should be corrected." }, length: { maximum: 1000, message: "Enter a shorter note, up to 1,000 characters." }

  scope :waiting, -> { where(answered_at: nil) }

  after_create_commit { SuperadminNotices.venue_correction_requested(self) }

  # Who sent it, for the superadmin page.
  def sender = [ user&.person&.name || user&.email_address, organization&.name ].compact_blank.join(", ")
end
