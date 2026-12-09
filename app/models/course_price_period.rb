# frozen_string_literal: true

# A price that holds for a stretch of days: a course's (production), or one
# run's own (course_offering). It has an optional name ("Early bird"), a
# price, an optional first day, and a last day given as a date or as a
# number of days before the first session. Outside every period a
# registration costs the regular price. CoursePrices decides which one
# applies on a day, and keeps two periods from covering the same day.
class CoursePricePeriod < ApplicationRecord
  belongs_to :production, optional: true
  belongs_to :course_offering, optional: true

  validates :price_cents, presence: true, numericality: { greater_than_or_equal_to: 0 }
  validates :ends_days_before, numericality: { greater_than_or_equal_to: 0, only_integer: true }, allow_nil: true
  validate :belongs_to_one, :ends_somewhere, :ends_after_it_starts

  scope :of_course, ->(production) { where(production_id: production, course_offering_id: nil) }

  def owner = course_offering || production

  # The last day it holds, for a run whose first session is on first_session.
  def last_day(first_session)
    ends_on || (first_session && ends_days_before && first_session - ends_days_before)
  end

  def label = name.presence || "Price"

  private

  def belongs_to_one
    errors.add(:base, "A price belongs to a course or to one run.") unless production_id.present? ^ course_offering_id.present?
  end

  def ends_somewhere
    errors.add(:base, "Choose the last day of this price.") unless ends_on.present? ^ ends_days_before.present?
  end

  def ends_after_it_starts
    errors.add(:base, "The last day is before the first day.") if starts_on && ends_on && ends_on < starts_on
  end
end
