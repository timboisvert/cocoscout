# frozen_string_literal: true

# Who teaches one date of a course's run, when that differs from the run's
# instructors (Tim, 2026-12-10: "each date of that run can be overridden and
# when you override at the date level you should be able to choose if it
# says instructor or guest instructor"). A date with any of these uses them
# in place of the run's. pay_cents is what that date pays the person, a line
# of its own on the run's payout (CoursePayoutCalculator).
class ShowInstructor < ApplicationRecord
  KINDS = { "instructor" => "Instructor", "guest" => "Guest instructor" }.freeze

  belongs_to :show
  belongs_to :person

  validates :person_id, uniqueness: { scope: :show_id }
  validates :kind, inclusion: { in: KINDS.keys }
  validates :pay_cents, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true

  def guest? = kind == "guest"

  def kind_words = KINDS.fetch(kind)
end
