# frozen_string_literal: true

module Manage
  # A course's own settings (CourseSetup): its regular price, its prices by
  # period, its seats, its instructors, and who pays the fees. Every run of
  # the course uses them unless the run has its own (the run's settings).
  # Three levels, like ticketing: Courses settings, then the course, then a
  # run. Each section is its own page, listed down the left
  # (shared/settings_layout; Tim, 2026-12-10).
  class CourseSetupsController < Manage::ManageController
    # Runs first (Tim, 2026-12-10: "shouldn't runs be at the top of the list
    # on the left?"), then the rest under headings, as ticketing's settings are.
    SECTIONS = {
      "runs" => "Runs", "instructors" => "Instructors",
      "price" => "Regular price", "periods" => "Prices by period", "fees" => "Fees", "payouts" => "Payouts",
      "seats" => "Seats", "approval" => "Approval", "waitlist" => "Waitlist", "next_run_list" => "Next run list"
    }.freeze
    # The headings the sections sit under in the side list and the phone's
    # sheet (SectionNavHelper#section_groups).
    SECTION_GROUPS = { "runs" => "The course", "instructors" => "The course",
                       "price" => "Money", "periods" => "Money", "fees" => "Money", "payouts" => "Money",
                       "seats" => "Registration", "approval" => "Registration", "waitlist" => "Registration", "next_run_list" => "Registration" }.freeze
    # Where each card's Save returns to.
    SECTION_OF_CARD = { "price" => "price", "spots" => "seats", "fees" => "fees", "waitlist" => "waitlist", "approval" => "approval",
                        "payouts" => "payouts", "payments" => "price" }.freeze

    before_action :set_course
    before_action :ensure_user_is_manager, except: :show

    def show
      # The section is one of SECTIONS' own names, never the address's text,
      # since the page renders the partial of that name.
      asked = params[:section].presence || SECTIONS.keys.first
      @section = SECTIONS.keys.find { |name| name == asked }
      return redirect_to(manage_course_setup_path(@production)) if @section.nil?

      @periods = CoursePricePeriod.of_course(@production.id).order(:ends_on, :id).to_a
      @runs = @production.course_offerings.where(status: CourseSetup::LIVE_STATUSES).order(:created_at).to_a
      @next_run_list = CourseWaitlistEntry.next_run_list.in_line.where(production_id: @production.id).to_a
    end

    def update
      case params[:card]
      when "price" then save_price
      when "spots" then save_spots
      when "fees" then save_fees
      when "waitlist" then save_waitlist
      when "approval" then save_approval
      when "payouts" then save_payouts
      when "payments" then save_payments
      else redirect_to manage_course_setup_path(@production)
      end
    end

    private

    def course_sections
      SECTIONS.map do |key, label|
        { key: key, label: label, group: SECTION_GROUPS[key], path: manage_course_setup_path(@production, section: (key unless key == SECTIONS.keys.first)) }
      end
    end
    helper_method :course_sections

    def set_course
      @production = Current.user.accessible_productions.courses.where(organization_id: Current.organization.id).find(params[:production_id])
      @setup = CourseSetup.ensure!(@production)
    end

    def save_price
      return save_pay_what_you_can if params[:pricing] == "pay_what_you_can"

      dollars = params[:price_dollars].to_s.strip
      return back(alert: "Enter a price. Enter 0 for a course that costs nothing.") if dollars.blank? || dollars.to_f.negative?

      @setup.update!(price_cents: (dollars.to_f * 100).round, pricing: "fixed")
      back(notice: "Saved. Every run that uses this course's prices costs #{helpers.number_to_currency(@setup.price_cents / 100.0)}.")
    end

    # Pay what you can (Tim, 2026-12-19): the minimum, and the amounts
    # students choose from when the course has its own.
    def save_pay_what_you_can
      result = CoursePricingWay.save!(@setup, params)
      return back(alert: result) if result.is_a?(String)

      minimum = @setup.price_cents.to_i
      back(notice: "Saved. #{@production.name} is Pay what you can#{", from #{helpers.number_to_currency(minimum / 100.0)}" if minimum.positive?}.")
    end

    def save_spots
      # Courses settings' seats, in place of the course's own.
      if params[:own_seats] == "0"
        @setup.update!(own_seats: false, capacity: Current.organization.course_capacity)
        return back(notice: "Saved. #{@production.name} uses Courses settings' seats.")
      end

      limited = params[:limit_spots] == "1"
      seats = params[:capacity].to_i
      return back(alert: "Enter how many seats each run has.") if limited && seats < 1

      attrs = { own_seats: true, capacity: limited ? seats : nil }
      # Sent only while the seats are limited: with no limit there is no number to show.
      attrs[:show_seats_left] = params[:show_seats_left] == "1" if params.key?(:show_seats_left)
      @setup.update!(attrs)
      back(notice: limited ? "Saved. Each run that uses this course's seats has #{seats}." : "Saved. Runs that use this course's seats have no limit.")
    end

    # The ways this course's students can pay over time: Courses settings',
    # or its own choice of them (CoursePaymentPlans).
    def save_payments
      own = params[:own_ways] == "1"
      @setup.update!(pay_over_time_choices: own ? CoursePaymentPlans.allowed(Current.organization) & Array(params[:ways]).map(&:to_s) : nil)
      back(notice: if !own then "Saved. #{@production.name} uses Courses settings' ways to pay over time."
                   elsif @setup.pay_over_time_choices.empty? then "Saved. #{@production.name}'s students pay in full."
                   else "Saved."
                   end)
    end

    def save_fees
      own = params[:own_fees] == "1"
      mode = params[:fee_mode].to_s
      return back(alert: "Choose who pays the fees.") if own && !CoursePricing::FEE_MODES.include?(mode)

      @setup.update!(fee_mode: own ? mode : nil)
      back(notice: "Saved.")
    end

    # Each registration is approved before the student is charged (CourseApproval).
    # When a run is paid out (CoursePayoutTiming). Runs with their own keep it.
    def save_payouts
      timing = params[:payout_timing].to_s
      return back(alert: "Choose when a run is paid out.") unless CoursePayoutTiming::WAYS.key?(timing)

      @setup.update!(payout_timing: timing)
      CoursePayoutTiming.changed!(@production.course_offerings.where(payout_timing: nil))
      back(notice: timing == "each_session" ? "Saved. Each run of #{@production.name} is paid out after each session." :
                                              "Saved. Each run of #{@production.name} is paid out when the run is over.")
    end

    def save_approval
      # Courses settings' approval, in place of the course's own.
      if params[:own_approval] == "0"
        @setup.update!(own_approval: false, approval_required: Current.organization.course_approval_required)
        return back(notice: "Saved. #{@production.name} uses Courses settings' approval.")
      end

      on = params[:approval_required] == "1"
      @setup.update!(own_approval: true, approval_required: on)
      back(notice: on ? "Saved. Each registration for #{@production.name} waits for your approval, and the student is charged only then." :
                        "Saved. Students register and pay for #{@production.name} straight away.")
    end

    # The course's own waitlist settings, or Courses settings' (CourseWaitlist).
    def save_waitlist
      unless params[:own_waitlist] == "1"
        @setup.update!(waitlist: nil, waitlist_offers: nil, waitlist_hold_hours: nil)
        return back(notice: "Saved. #{@production.name} uses Courses settings' waitlist.")
      end

      on = params[:waitlist] == "1"
      offers = params[:waitlist_offers].to_s
      hours = params[:waitlist_hold_hours].to_i
      if on
        return back(alert: "Choose how a seat that comes back is offered.") unless CourseWaitlist::OFFERS.key?(offers)
        return back(alert: "Enter how many hours an offer holds a seat, from 1 to 336.") unless CourseWaitlist::HOLD_HOURS.cover?(hours)

        @setup.update!(waitlist: true, waitlist_offers: offers, waitlist_hold_hours: hours)
        back(notice: "Saved. A full run of #{@production.name} takes a waitlist.")
      else
        @setup.update!(waitlist: false)
        back(notice: "Saved. A full run of #{@production.name} takes no waitlist.")
      end
    end

    def back(**flash)
      redirect_to manage_course_setup_path(@production, section: SECTION_OF_CARD[params[:card].to_s].then { |s| s unless s == SECTIONS.keys.first }), **flash
    end
  end
end
