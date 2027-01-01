# frozen_string_literal: true

module Manage
  # Org-level course settings. Today the only topic is how the organization gets
  # paid its course revenue — CocoScout collects registration money and remits
  # the org's share to its own Stripe Connect account, and this is where that
  # bank gets connected. Lives in Courses (a free module), not the Pro-only
  # Money section. Uses the shared settings layout, so a second topic (refund
  # policy, instructor defaults) is just a new entry in SECTIONS.
  class CourseSettingsController < Manage::ManageController
    SECTIONS = %w[payments fees taxes seats approval waitlists reminders].freeze
    DEFAULT_SECTION = "payments"

    before_action :set_section, only: %i[show]
    before_action :ensure_owner_or_manager_only, except: %i[show]

    def show
      @organization = Current.organization
      @tax = TicketTaxSetting.current(@organization, kind: "courses") if @section == "taxes"
      # Re-sync from Stripe so a just-finished (or still-verifying) account is
      # reflected here even when the account.updated webhook didn't reach us.
      if @organization.connect_account_started? && Stripe.api_key.present?
        begin
          @account_status = StripeConnectService.new(@organization).refresh_status
        rescue StripeConnectService::Error => e
          Rails.logger.warn("Course settings: status refresh failed — #{e.message}")
        end
      end
    end

    # The one course-tax setting: name, percentage, added or included.
    def update_tax
      tax = params.fetch(:tax, {}).permit(:name, :percent, :mode)
      rule = TicketTaxSetting.save!(Current.organization, kind: "courses", name: tax[:name], percent: tax[:percent], mode: tax[:mode])
      redirect_to manage_course_settings_section_path(section: "taxes"), notice: rule ? "Tax on courses saved." : "Courses now carry no tax."
    rescue ArgumentError, ActiveRecord::RecordInvalid => e
      redirect_to manage_course_settings_section_path(section: "taxes"), alert: e.message
    end

    # Who pays our 50 cents and card processing on a registration: the
    # student on top of the price, or the organization out of it.
    # Whether a full run takes a waitlist, how a seat that comes back is
    # offered, and how long an offer holds it (CourseWaitlist). A course can
    # have its own.
    def update_waitlists
      section = manage_course_settings_section_path(section: "waitlists")
      on = params[:course_waitlist] == "1"
      offers = params[:course_waitlist_offers].to_s
      hours = params[:course_waitlist_hold_hours].to_i
      if on
        return redirect_to(section, alert: "Choose how a seat that comes back is offered.") unless CourseWaitlist::OFFERS.key?(offers)
        return redirect_to(section, alert: "Enter how many hours an offer holds a seat, from 1 to 336.") unless CourseWaitlist::HOLD_HOURS.cover?(hours)

        Current.organization.update!(course_waitlist: true, course_waitlist_offers: offers, course_waitlist_hold_hours: hours)
        redirect_to section, notice: "A full run takes a waitlist."
      else
        Current.organization.update!(course_waitlist: false)
        redirect_to section, notice: "A full run takes no waitlist."
      end
    end

    def update_fees
      mode = params[:course_fee_mode].to_s
      return redirect_to(manage_course_settings_section_path(section: "fees"), alert: "Choose who pays the fees.") unless CoursePricing::FEE_MODES.include?(mode)

      attrs = { course_fee_mode: mode }
      # How a course's price is shown to students: all in, or before taxes and fees.
      attrs[:course_price_display] = params[:course_price_display] if TicketingProfile::PRICE_DISPLAYS.include?(params[:course_price_display].to_s)
      Current.organization.update!(attrs)
      redirect_to manage_course_settings_section_path(section: "fees"),
                  notice: mode == "buyer" ? "Students pay the fees on top of your prices." : "The fees come out of your prices."
    end

    # How instructors are paid on the Producer plan (CourseInstructorPay).
    def update_instructor_pay
      way = params[:course_instructor_pay].to_s
      back = manage_course_settings_section_path(section: "payments")
      return redirect_to(back, alert: "On Pro, instructors are paid from your payout run.") unless CourseInstructorPay.chosen?(Current.organization)
      return redirect_to(back, alert: "Choose how instructors are paid.") unless CourseInstructorPay::WAYS.key?(way)

      Current.organization.update!(course_instructor_pay: way)
      redirect_to back, notice: way == "self" ? "You pay your instructors yourself." : "CocoScout pays your instructors, for $5.00 per person paid per month."
    end

    # How courses can be priced (Pay what you can, Tim 2026-12-19): the same
    # box the box office has, for courses. Off for every organization until
    # it's switched on, and it can't be switched off while a course uses it.
    # Can students pay for a course over time, and the ways they can choose
    # from (1.7, CoursePaymentPlans). Plans already started keep going.
    def update_pay_over_time
      section = manage_course_settings_section_path(section: "fees")
      unless params[:course_pay_over_time] == "1"
        Current.organization.update!(course_pay_over_time: false)
        return redirect_to(section, notice: "Saved. Students pay for a course in full. Payments already agreed to keep going.")
      end

      ways = CoursePaymentPlans::WAYS & Array(params[:ways]).map(&:to_s)
      return redirect_to(section, alert: "Choose at least one way students can pay over time.") if ways.empty?

      Current.organization.update!(course_pay_over_time: true, course_pay_over_time_choices: ways)
      redirect_to section, notice: "Saved. Students can pay for a course over time."
    end

    def update_pricing
      organization = Current.organization
      section = manage_course_settings_section_path(section: "fees")
      if params[:course_pwyc_enabled] == "1"
        organization.update!(course_pwyc_enabled: true,
                             course_pwyc_amounts: PricingOptions.amounts_from(params.dig(:course, :pwyc_amounts)).presence || PricingOptions::DEFAULT_AMOUNTS,
                             course_pwyc_another_amount: params.dig(:course, :pwyc_another_amount) == "1")
        amounts = organization.course_pwyc_amounts.map { |c| helpers.number_to_currency(c / 100.0).delete_suffix(".00") }.to_sentence
        redirect_to section, notice: "Saved. Courses and runs can choose Pay what you can, from #{amounts}#{', or another amount' if organization.course_pwyc_another_amount?}."
      else
        users = PricingOptions.course_users(organization)
        if users.any?
          flash[:pwyc_in_use] = users
          return redirect_to(section)
        end

        organization.update!(course_pwyc_enabled: false)
        redirect_to section, notice: "Saved. Courses are priced at a fixed price."
      end
    end

    # How many students a run takes, for every course without its own, and
    # whether students see how many seats are left.
    def update_seats
      organization = Current.organization
      section = manage_course_settings_section_path(section: "seats")
      limited = params[:limit_spots] == "1"
      seats = params[:capacity].to_i
      return redirect_to(section, alert: "Enter how many seats each run has.") if limited && seats < 1

      attrs = { course_capacity: limited ? seats : nil }
      # Sent only while the seats are limited: with no limit there is no number to show.
      attrs[:course_show_seats_left] = params[:show_seats_left] == "1" if params.key?(:show_seats_left)
      ActiveRecord::Base.transaction do
        organization.update!(attrs)
        CourseSetup.take_courses_settings_seats!(organization)
      end
      redirect_to section, notice: limited ? "Saved. Each run has #{seats} seats, unless its course or the run has its own." :
                                             "Saved. Runs have no limit, unless a course or a run has its own."
    end

    # Whether each registration waits for the team, for every course without its own.
    def update_approval
      on = params[:approval_required] == "1"
      Current.organization.update!(course_approval_required: on)
      redirect_to manage_course_settings_section_path(section: "approval"),
                  notice: on ? "Saved. Each registration waits for your approval, unless a course has its own setting." :
                               "Saved. Students register and pay straight away, unless a course has its own setting."
    end

    # How many days before each class session students get their reminder.
    def update_reminders
      days = params[:course_reminder_days_before].presence&.to_i
      days = nil unless days&.between?(1, 30)
      Current.organization.update!(course_reminder_days_before: days)
      redirect_to manage_course_settings_section_path(section: "reminders"), notice: days ? "Students get a reminder #{helpers.pluralize(days, 'day')} before each session." : "Reminders are off."
    end

    # Kick off (or resume) Stripe Express onboarding for the organization.
    def connect
      start_bank_onboarding
    end

    # Stripe redirects here when the onboarding link expires — hand back a fresh one.
    def connect_refresh
      start_bank_onboarding
    end

    # Stripe redirects here after the org finishes (or exits) onboarding. The
    # connect flow is started from more than just this settings page (e.g. a
    # collected contract payment's "Connect your bank"), so honor the return_to
    # it was launched with instead of dumping everyone on the courses page.
    def connect_return
      StripeConnectService.new(Current.organization).sync_account
      notice = if Current.organization.can_receive_payouts?
        "Your organization's bank is connected — money we collect for you can be sent straight to your bank."
      else
        "Almost there — finish the remaining steps so your organization can get paid."
      end
      redirect_to return_to_path || manage_course_settings_path, notice: notice
    rescue StripeConnectService::Error
      redirect_to return_to_path || manage_course_settings_path,
        alert: "We couldn't confirm your bank setup. Please try again."
    end

    private

    def sections
      SECTIONS.map do |key|
        { key: key, label: key.titleize, path: manage_course_settings_section_path(section: key) }
      end
    end
    helper_method :sections

    def set_section
      @section = params[:section].presence || DEFAULT_SECTION
      redirect_to manage_course_settings_path unless @section.in?(SECTIONS)
    end

    def start_bank_onboarding
      url = StripeConnectService.new(Current.organization).onboarding_link(
        return_url: manage_course_settings_return_url(return_to: return_to_path),
        refresh_url: manage_course_settings_refresh_url(return_to: return_to_path)
      )
      redirect_to url, allow_other_host: true
    rescue StripeConnectService::Error => e
      redirect_to return_to_path || manage_course_settings_path, alert: "Couldn't start bank setup: #{e.message}"
    end

    # Only a same-app relative path may ride the Stripe round-trip back, so
    # ?return_to= can't be used as an open redirect.
    def return_to_path
      path = params[:return_to].to_s
      path if path.start_with?("/") && !path.start_with?("//")
    end
  end
end
