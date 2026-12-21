# frozen_string_literal: true

module Manage
  class CourseOfferingPayoutsController < Manage::ManageController
    before_action :load_course_offering
    before_action :load_payout, except: %i[show calculate]
    # Production team viewers look; managers change things (Tim, 2026-10-17).
    before_action :ensure_user_is_manager, except: %i[show]

    # The Payout page is the run's Money now (the courses refresh, 2026-12-21);
    # every link and bookmark to it lands there.
    def show
      redirect_to manage_course_money_path(@course_offering), notice: flash[:notice], alert: flash[:alert]
    end

    # Add this course's payouts (instructors + the org's remainder) to the org's
    # open payout run — the same performer run everyone else rides. Payees who
    # haven't connected a bank are left owed and can be added to a later run
    # once they're ready.
    def add_to_run
      result = CoursePayoutRunService.add_to_run!(@payout, added_by: Current.user)

      if result.added.positive?
        notice = "Added #{result.added} #{'payout'.pluralize(result.added)} to the payout run."
        if result.skipped.positive?
          notice += " #{result.skipped} still can't be paid until a bank is connected."
        end
        redirect_to manage_course_offering_payout_path(@course_offering), notice: notice
      else
        redirect_to manage_course_offering_payout_path(@course_offering),
          alert: "Nothing could be added yet — payees need to connect a bank before they can be paid."
      end
    end

    def calculate
      calculator = CoursePayoutCalculator.new(@course_offering)
      @payout = calculator.calculate!

      redirect_to manage_course_offering_payout_path(@course_offering),
        notice: "Payout set up successfully."
    end

    def recalculate
      unless @course_offering.contract&.revenue_share? || @course_offering.contract&.ticket_revenue_minus_fee?
        redirect_to manage_course_offering_payout_path(@course_offering),
          alert: "Recalculate is only available for contract-based payouts."
        return
      end

      unless @payout.can_recalculate?
        redirect_to manage_course_offering_payout_path(@course_offering),
          alert: "Cannot recalculate — payout has not been calculated yet."
        return
      end

      # Reset paid status so the payout can be re-evaluated
      if @payout.paid?
        @payout.update!(status: "calculated", paid_at: nil)
      end

      calculator = CoursePayoutCalculator.new(@course_offering)
      @payout = calculator.calculate!

      redirect_to manage_course_offering_payout_path(@course_offering),
        notice: "Payout recalculated successfully."
    end

    # Offline fallback: record that an instructor was paid another way (cash/check/
    # Zelle/etc.) when they can't be paid through a Stripe run. Settles the payout
    # once every line is paid, so the course leaves "awaiting payout".
    def mark_line_item_paid
      line_item = @payout.line_items.find(params[:line_item_id])
      method = params[:method].presence_in(ShowPayoutLineItem::MANUAL_PAYMENT_METHODS) || "other"
      line_item.mark_paid!(user: Current.user, method: method, notes: params[:notes].presence)

      if @payout.line_items.reload.all?(&:paid?) && !@payout.paid?
        @payout.update!(status: "paid", paid_at: Time.current)
      end

      redirect_to manage_course_offering_payout_path(@course_offering), notice: "Recorded as paid another way."
    rescue ActiveRecord::RecordNotFound
      redirect_to manage_course_offering_payout_path(@course_offering), alert: "That payout line wasn't found."
    end

    def update_revenue_override
      override = params[:total_revenue_override_cents]

      if override.present?
        # Convert dollar amount to cents
        override_cents = (override.to_f * 100).round
        @payout.update!(total_revenue_override_cents: override_cents)
      else
        @payout.update!(total_revenue_override_cents: nil)
      end

      # Recalculate with the override
      calculator = CoursePayoutCalculator.new(@course_offering)
      calculator.calculate!

      redirect_to manage_course_offering_payout_path(@course_offering),
        notice: "Revenue override updated and payout recalculated."
    end

    private

    def load_course_offering
      @course_offering = CourseOffering.find(params[:course_offering_id]) # rubocop:disable CocoScout/UnscopedFind -- org ownership checked immediately below (production.organization)
      unless @course_offering.production.organization == Current.organization
        redirect_to manage_course_offerings_path, alert: "Course offering not found."
        return
      end
      @production = @course_offering.production
      unless Current.user.accessible_productions.include?(@production)
        redirect_to manage_course_offerings_path, alert: "You do not have access to this course offering."
      end
    end

    def load_payout
      @payout = @course_offering.course_offering_payout
      return if @payout

      redirect_to manage_course_money_path(@course_offering), alert: "Nothing has come in for this run yet."
    end
  end
end
