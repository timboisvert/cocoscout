# frozen_string_literal: true

# One of a course's instructors: who teaches every run of the course, and
# how they are paid from a run, unless a run has its own instructors
# (course_offerings.own_instructors) or a date has its own (ShowInstructor).
# CourseInstructors is the one place that reads and copies the levels.
class CourseInstructor < ApplicationRecord
  belongs_to :production
  belongs_to :person

  validates :person_id, uniqueness: { scope: :production_id }
  validates :payout_type, inclusion: { in: CourseOfferingInstructor::PAYOUT_TYPES }
  validates :payout_percentage, numericality: { greater_than: 0, less_than_or_equal_to: 100 }, allow_nil: true
  validates :payout_cents, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  # "60% of what the run takes in", "$250 per run", or "No payout".
  def pay_words
    CourseInstructors.pay_words(payout_type, payout_percentage, payout_cents)
  end
end
