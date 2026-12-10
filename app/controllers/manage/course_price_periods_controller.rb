# frozen_string_literal: true

module Manage
  # A course's prices by period, or one run's own (CoursePricePeriod).
  # CoursePrices keeps two of them from covering the same day: one that
  # overlaps another is refused, and one that sits inside another splits it
  # in two after the person confirms the line that says so.
  class CoursePricePeriodsController < Manage::ManageController
    before_action :ensure_user_is_manager
    before_action :set_owner, only: :create
    before_action :set_period, only: %i[update destroy]

    def create
      save(nil)
    end

    def update
      save(@period)
    end

    def destroy
      @period.destroy!
      redirect_to back_path, notice: "#{@period.label} removed."
    end

    private

    def courses
      Current.user.accessible_productions.courses.where(organization_id: Current.organization.id)
    end

    def set_owner
      @owner = if params[:run_id].present?
        CourseOffering.where(production_id: courses.select(:id)).find(params[:run_id])
      else
        courses.find(params[:production_id])
      end
    end

    def set_period
      runs = CourseOffering.where(production_id: courses.select(:id))
      @period = CoursePricePeriod.where(production_id: courses.select(:id)).or(CoursePricePeriod.where(course_offering_id: runs.select(:id))).find(params[:id])
      @owner = @period.owner
    end

    def save(period)
      return redirect_to(back_path, alert: "Turn on this run's own prices first.") if @owner.is_a?(CourseOffering) && !@owner.own_prices?

      attrs = period_attrs
      return redirect_to(back_path, alert: "Enter this price's amount.") if attrs[:price_cents].nil?
      if @owner.is_a?(Production) && attrs[:ends_days_before].nil?
        return redirect_to(back_path, alert: "Enter how many days before the first session this price ends.")
      end

      result = CoursePrices.save!(@owner, attrs, period: period, split: params[:split] == "1")
      if result.ok?
        redirect_to back_path, notice: "#{result.period.label} saved."
      elsif result.split
        # One confirming line, shown on the page with a button that sends
        # the same price again.
        redirect_to back_path(split_line: result.split, period: params.require(:period).permit(*PERMITTED).to_h)
      else
        redirect_to back_path, alert: result.error
      end
    end

    PERMITTED = %i[name price_dollars starts_on ends ends_on ends_days_before].freeze

    def period_attrs
      raw = params.require(:period).permit(*PERMITTED)
      # A course's price is counted in days before the first session and has
      # no first day; a run's own can end on a date (CoursePricePeriod).
      course = @owner.is_a?(Production)
      by_days = course || raw[:ends] == "days"
      dollars = raw[:price_dollars].to_s.strip
      { name: raw[:name].to_s.squish.presence,
        price_cents: dollars.blank? || dollars.to_f.negative? ? nil : (dollars.to_f * 100).round,
        starts_on: course ? nil : parse_day(raw[:starts_on]),
        ends_on: by_days ? nil : parse_day(raw[:ends_on]),
        ends_days_before: by_days ? raw[:ends_days_before].presence&.to_i : nil }
    end

    def parse_day(text)
      Date.iso8601(text.to_s)
    rescue ArgumentError
      nil
    end

    # from_run: the course's periods were changed on the settings of its
    # only run, which shows them as its own (CourseOffering#only_run?).
    def back_path(**extra)
      from_run = @owner.is_a?(Production) && params[:from_run].present? && @owner.course_offerings.find_by(id: params[:from_run])
      return manage_edit_course_offering_path(from_run, tab: 3, **extra) if from_run

      if @owner.is_a?(CourseOffering)
        manage_edit_course_offering_path(@owner, tab: 3, **extra)
      else
        manage_course_setup_path(@owner, section: "periods", **extra)
      end
    end
  end
end
