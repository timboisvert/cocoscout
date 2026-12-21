# frozen_string_literal: true

# How a course's instructors are paid, by the organization's plan (the
# courses refresh, Tim 2026-12-21).
#
#   * On Pro they join the organization's one payout run, and the monthly
#     bill carries $3 per person paid. Nothing here changes that.
#   * On the Producer plan there is no monthly bill, so the organization
#     chooses (Courses settings, Payments): CocoScout pays them, at $5.00
#     per person paid per month from the course's held money, or the
#     organization receives everything the course keeps and pays them itself.
class CourseInstructorPay
  WAYS = { "self" => "You pay them yourself", "cocoscout" => "CocoScout pays them" }.freeze
  FEE_CENTS = CourseInstructorPayFee::AMOUNT_CENTS

  # Whether the choice is this organization's to make: no paid plan.
  def self.chosen?(organization) = !organization.on_paid_plan?

  def self.way(organization)
    WAYS.key?(organization.course_instructor_pay) ? organization.course_instructor_pay : "self"
  end

  # The organization pays its instructors itself, outside CocoScout.
  def self.by_the_organization?(organization) = chosen?(organization) && way(organization) == "self"

  # CocoScout pays them and takes the $5.00.
  def self.charged?(organization) = chosen?(organization) && way(organization) == "cocoscout"
end
