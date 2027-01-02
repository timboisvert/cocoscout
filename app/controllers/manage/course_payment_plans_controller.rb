# frozen_string_literal: true

module Manage
  # Paying for a course over time (CoursePaymentPlans): the ways one run
  # with its own prices offers, and what the course's team chooses about a
  # student's payments from the run's list: try the card again, or stop
  # the payments. (Refund and remove is the run's own action.)
  class CoursePaymentPlansController < Manage::ManageController
    before_action :ensure_user_is_manager
    before_action :set_run
    before_action :set_plan, only: %i[retry stop]

    def ways
      own = params[:own_ways] == "1"
      @run.update!(pay_over_time_choices: own ? CoursePaymentPlans.allowed(Current.organization) & Array(params[:ways]).map(&:to_s) : nil)
      redirect_to manage_edit_course_offering_path(@run, tab: 3),
                  notice: if !own then "Saved. This run uses the course's ways to pay over time."
                          elsif @run.pay_over_time_choices.empty? then "Saved. This run's students pay in full."
                          else "Saved."
                          end
    end

    # Try the card again: the payment that was missed, one more time, now.
    def retry
      payment = @plan.payments.find { |row| row.status == "failed" } || @plan.payments.find { |row| row.status == "due" && row.due_on <= Date.current }
      return back(alert: "#{name} has no payment waiting to be paid.") unless payment

      amount = helpers.number_to_currency(payment.total_cents / 100.0)
      if CoursePaymentPlans.retry!(payment)
        back(notice: "#{name}'s card was charged #{amount}.")
      else
        back(alert: "#{name}'s card couldn't be charged #{amount}. #{name} was emailed, and is still registered.")
      end
    rescue CoursePaymentPlans::Error => e
      back(alert: e.message)
    end

    # Stop the payments: nothing more is charged, and the student stays.
    def stop
      CoursePaymentPlans.stop!(@plan, by: Current.user)
      back(notice: "#{name}'s payments are stopped. #{name} is still registered, and their card won't be charged again.")
    rescue CoursePaymentPlans::Error => e
      back(alert: e.message)
    end

    private

    def set_run
      @run = CourseOffering.joins(:production).merge(Current.user.accessible_productions.where(organization_id: Current.organization.id)).find(params[:id])
    end

    def set_plan
      @registration = @run.course_registrations.find(params[:registration_id])
      @plan = CoursePaymentPlans.plan_for(@registration)
      back(alert: "#{name} isn't paying over time.") unless @plan
    end

    def name = @registration.person&.name || "The student"

    def back(**flash)
      redirect_to manage_course_offering_path(@run), **flash
    end
  end
end
