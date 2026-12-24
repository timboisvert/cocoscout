# frozen_string_literal: true

module Manage
  # A run's Money (the courses refresh, Tim 2026-12-21: "The money is
  # related to the course and the run, not the session"): what came in, who
  # is paid, and paying it, one section of the run's page. It took the place
  # of the Payout page and the Money statement. In Courses, which every plan
  # has, never the Money section.
  class CourseMoneyController < Manage::ManageController
    before_action :load_course_offering
    # Production team viewers look; managers change things (Tim, 2026-10-17).
    before_action :ensure_user_is_manager, except: %i[show payments]
    before_action :load_payout, only: %i[pay add_to_run mark_paid]

    def show
      @money = CourseRunMoney.new(@course_offering)
    end

    # Every payment, refund, and payout of the run, one line each.
    def payments
      @statement = CourseMoneyStatement.new(@course_offering)
    end

    # Producer plan: everyone CocoScout pays from this run, paid now from the
    # money CocoScout holds (CourseProducerPayout).
    def pay
      unless Current.organization.manageable_by?(Current.user)
        return back(alert: "Only an organization owner or manager can send payouts.")
      end
      return back(alert: "Pay this run from your payout run, in Money.") unless CourseInstructorPay.chosen?(Current.organization)
      return back(alert: "This run is paid out when it is over.") if CourseRunMoney.new(@course_offering).waiting_for_the_end?

      result = CourseProducerPayout.pay!(@payout, by: Current.user)
      result.ok? ? back(notice: result.message) : back(alert: result.message)
    end

    # Pro: this run's people join the organization's one payout run.
    def add_to_run
      return back(alert: "This run is paid out when it is over.") if CourseRunMoney.new(@course_offering).waiting_for_the_end?

      result = CoursePayoutRunService.add_to_run!(@payout, added_by: Current.user)
      if result.added.positive?
        words = "Added #{result.added} #{'person'.pluralize(result.added)} to the payout run."
        words += " #{result.skipped} can't be paid until they add a bank account." if result.skipped.positive?
        back(notice: words)
      else
        back(alert: "Nobody could be added yet. Each person needs a bank account before they can be paid.")
      end
    end

    # What one instructor is paid from this run alone: the run takes its own
    # instructors, with this person's pay changed (CourseInstructors).
    def change_pay
      row = @course_offering.course_offering_instructors.find_by(person_id: params[:person_id])
      return back(alert: "That instructor isn't on this run.") unless row
      return back(alert: "This run is paid by its contract.") if CourseRunMoney.new(@course_offering).contract
      return back(alert: "This run is already paid.") if @course_offering.course_offering_payout&.paid?

      pay = CourseInstructors.pay_from_form(params[:payout_type], params[:payout_value])
      if pay[:payout_type] == "percentage" && !pay[:payout_percentage].to_f.between?(0.01, 100)
        return back(alert: "Enter a share between 1 and 100 percent.")
      end

      CourseOffering.transaction do
        row.update!(pay)
        @course_offering.update_columns(own_instructors: true)
        # A run with money in and no payout yet gets one, so the new pay shows.
        CourseRunMoney.new(@course_offering)
        CourseInstructors.changed!(@course_offering)
        CoursePayoutCalculator.new(@course_offering.reload).instructor_rule_changed!(row.person)
      end
      back(notice: "#{row.person.name} is paid #{CourseInstructors.pay_words(pay[:payout_type], pay[:payout_percentage], pay[:payout_cents]).sub(/\ANo payout\z/, 'nothing').sub('a run', 'this run').sub('per run', 'for this run')}.")
    rescue ActiveRecord::RecordInvalid => e
      back(alert: e.record.errors.full_messages.to_sentence)
    end

    # A person paid outside CocoScout: cash, a check, or another way.
    def mark_paid
      line = @payout.line_items.find(params[:line_item_id])
      method = params[:method].presence_in(ShowPayoutLineItem::MANUAL_PAYMENT_METHODS) || "other"
      line.mark_paid!(user: Current.user, method: method, notes: params[:notes].presence)
      @payout.settle_if_fully_paid! if organization_paid?
      back(notice: "#{line.payee_name} is marked as paid.")
    end

    private

    def back(**flash) = redirect_to(manage_course_money_path(@course_offering), **flash)

    # The organization's own share has gone out, or never rides a run.
    def organization_paid?
      CocoScoutBalance.pooled?(Current.organization) || PayoutContribution.find_by(source: @payout)&.payout_batch_item&.paid?
    end

    def load_payout
      # A run that has taken money has a payout, whether or not its Money was opened first.
      @payout = CourseRunMoney.new(@course_offering).payout
      back(alert: "Nothing has come in for this run yet.") unless @payout
    end

    def load_course_offering
      @course_offering = CourseOffering.find(params[:course_offering_id]) # rubocop:disable CocoScout/UnscopedFind -- org ownership checked immediately below (production.organization)
      unless @course_offering.production.organization == Current.organization
        redirect_to manage_course_offerings_path, alert: "Course not found."
        return
      end
      @production = @course_offering.production
      return if Current.user.accessible_productions.include?(@production)

      redirect_to manage_course_offerings_path, alert: "You do not have access to this course."
    end
  end
end
