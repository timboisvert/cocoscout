# frozen_string_literal: true

# Records that an org has finalized (and notified staff about) a given week of
# the staffing schedule. A row exists only once a week has been finalized at
# least once; re-finalizing updates finalized_at (the last time staff were
# notified). Until a week is finalized, staff can't see their draft assignments.
class StaffingFinalization < ApplicationRecord
  # A week made final (or taken back to a draft) puts its shifts on, or
  # takes them off, the calendars of the people scheduled.
  include KeptOnPersonalCalendars

  def personal_calendar_whose = { organization_id: organization_id, week_start: week_start.to_s }

  belongs_to :organization
  belongs_to :finalized_by, class_name: "User", optional: true

  validates :week_start, presence: true,
            uniqueness: { scope: :organization_id }

  scope :finalized, -> { where.not(finalized_at: nil) }

  def finalized?
    finalized_at.present?
  end

  # Has this organization published the week this time falls in? Staff see
  # every shift of a published week on My Shifts, told or not.
  def self.published?(organization, time)
    finalized.exists?(organization_id: organization.id, week_start: time.to_date.beginning_of_week)
  end
end
