# frozen_string_literal: true

module Manage
  # Approving or declining a request for a seat in a course that approves
  # each registration (CourseApproval). Approving charges the student's
  # saved card; declining charges nothing.
  class CourseApprovalsController < Manage::ManageController
    before_action :ensure_user_is_manager
    before_action :set_registration

    def approve
      result = CourseApproval.approve!(@registration, by: Current.user)
      name = @registration.person&.name || "The student"
      if result == :confirmed
        paid = @registration.total_cents.positive? ? " Their card was charged #{helpers.number_to_currency(@registration.total_cents / 100.0)}." : ""
        back(notice: "#{name} is registered.#{paid}")
      elsif result == :processing
        back(notice: "#{name} is approved. Their payment is still going through, and they are registered as soon as it clears.")
      else
        back(notice: "#{name} is approved, but their saved card couldn't be charged. Their seat is held for #{CourseApproval::PAY_WITHIN.in_days.to_i} days, and they've been emailed a link to pay.")
      end
    rescue CourseApproval::Error, CourseCheckoutSettlement::Error => e
      back(alert: e.message)
    rescue Stripe::StripeError => e
      Rails.logger.error("[CourseApprovals] registration #{@registration.id}: #{e.message}")
      # A charge that went through before the error stands, so never say nothing
      # was charged: trying again uses the same charge and never makes a second.
      back(alert: "We couldn't reach our payment provider, so #{@registration.person&.name || 'the student'} isn't registered yet. Try again in a moment. Their card is never charged twice.")
    end

    def decline
      CourseApproval.decline!(@registration, by: Current.user)
      back(notice: "#{@registration.person&.name || 'The student'}'s request was declined. Nothing was charged, and they've been emailed.")
    rescue CourseApproval::Error => e
      back(alert: e.message)
    end

    private

    # A registration in one of this organization's courses.
    def set_registration
      @registration = CourseRegistration.joins(course_offering: :production)
                                        .where(productions: { organization_id: Current.organization.id, id: Current.user.accessible_productions.select(:id) })
                                        .find(params[:id])
      @course_offering = @registration.course_offering
    end

    def back(**flash)
      # Back to To approve while anyone is still waiting, else to the students.
      still = CourseApproval.waiting(@course_offering).exists?
      redirect_to (still ? manage_course_offering_approvals_path(@course_offering) : manage_course_offering_path(@course_offering)), **flash
    end
  end
end
