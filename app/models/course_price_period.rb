# frozen_string_literal: true

# A price that holds for a stretch of days: a course's (production), or one
# run's own (course_offering). It has an optional name ("Early bird"), a
# price, and a last day. Outside every period a registration costs the
# regular price. CoursePrices decides which one applies on a day, and keeps
# two periods from covering the same day.
#
# A course's period ends a number of days before the first session, so it
# lands on the right day for every run (Tim, 2026-12-10: "if we run another
# run, I don't want it to say January third, it should be like April"). It
# has no first day: it holds from the day registration opens, or from the
# day after the course's period that ends before it. A run's own period can
# end on a date or in days before, and can have a first day.
class CoursePricePeriod < ApplicationRecord
  # The number of days offered when a price by period is added (Tim,
  # 2026-12-10: "I would make the default twenty eight days").
  DEFAULT_DAYS_BEFORE = 28

  belongs_to :production, optional: true
  belongs_to :course_offering, optional: true

  validates :price_cents, presence: true, numericality: { greater_than_or_equal_to: 0 }
  validates :ends_days_before, numericality: { greater_than_or_equal_to: 0, only_integer: true }, allow_nil: true
  validate :belongs_to_one, :ends_somewhere, :ends_after_it_starts, :course_counts_in_days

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

  def course_counts_in_days
    return if production_id.blank?

    errors.add(:base, "Enter how many days before the first session this price ends.") if ends_on.present? && ends_days_before.blank?
    errors.add(:base, "A course's price has no first day of its own.") if starts_on.present?
  end

  def ends_after_it_starts
    errors.add(:base, "The last day is before the first day.") if starts_on && ends_on && ends_on < starts_on
  end
end
