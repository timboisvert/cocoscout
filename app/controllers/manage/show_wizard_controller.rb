# frozen_string_literal: true

module Manage
  class ShowWizardController < Manage::ManageController
    before_action :set_production, except: [ :select_production, :save_production_selection ]
    before_action :check_production_access, except: [ :select_production, :save_production_selection ]
    before_action :ensure_user_is_manager, except: [ :select_production, :save_production_selection ]
    before_action :load_wizard_state, except: [ :select_production, :save_production_selection ]

    # Step 0: Select Production (when entering from org-level)
    def select_production
      @productions = Current.user.accessible_productions.schedulable.order(:name)
      # With exactly one schedulable production there is nothing to pick.
      redirect_to manage_shows_wizard_path(@productions.first) and return if @productions.one?
    end

    def save_production_selection
      production_id = params[:production_id]

      if production_id.blank?
        flash.now[:alert] = "Please select a production"
        @productions = Current.user.accessible_productions.schedulable.order(:name)
        render :select_production, status: :unprocessable_content and return
      end

      production = Current.user.accessible_productions.schedulable.find_by(id: production_id)
      unless production
        flash.now[:alert] = "Production not found"
        @productions = Current.user.accessible_productions.schedulable.order(:name)
        render :select_production, status: :unprocessable_content and return
      end

      # Redirect to the production-level wizard
      redirect_to manage_shows_wizard_path(production)
    end

    # Step 1: Event Type - What kind of event?
    def event_type
      # Handle duplication: pre-populate from existing show
      if params[:duplicate].present? && @wizard_state.blank?
        original_show = @production.shows.find_by(id: params[:duplicate])
        if original_show
          @wizard_state = {
            event_type: original_show.event_type,
            date_and_time: original_show.date_and_time,
            location_id: original_show.location_id,
            location_space_id: original_show.location_space_id,
            is_online: original_show.is_online,
            place_to_be_announced: original_show.place_to_be_announced,
            online_location_info: original_show.online_location_info,
            secondary_name: original_show.secondary_name,
            casting_enabled: Show.casting_default_for(@production, original_show.event_type, like: original_show),
            public_profile_visible: original_show.public_profile_visible,
            event_frequency: "single",
            duplicating_from: original_show.id
          }.with_indifferent_access
          save_wizard_state
          flash.now[:notice] = "Duplicating from: #{original_show.display_name}"
        end
      end

      @wizard_state[:event_type] ||= "show"
    end

    def save_event_type
      @wizard_state[:event_type] = params[:event_type]

      unless EventTypes.all.include?(@wizard_state[:event_type])
        flash.now[:alert] = "Please select an event type"
        render :event_type, status: :unprocessable_content and return
      end

      # Set defaults based on event type. Call time defaults to OFF in the
      # wizard — the manager opts in with the toggle on the schedule step.
      @wizard_state[:casting_enabled] = Show.casting_default_for(@production, @wizard_state[:event_type])
      @wizard_state[:call_time_enabled] = false

      save_wizard_state
      redirect_to manage_shows_wizard_schedule_path(@production)
    end

    # Step 2: Schedule - When is the event?
    def schedule
      @wizard_state[:event_frequency] ||= "single"
      @wizard_state[:date_and_time] ||= 1.week.from_now.change(hour: 19, min: 0)
    end

    def save_schedule
      @wizard_state[:event_frequency] = params[:event_frequency]
      @wizard_state[:date_and_time] = params[:date_and_time]
      @wizard_state[:duration_minutes] = params[:duration_minutes].presence&.to_i
      @wizard_state[:recurrence_pattern] = params[:recurrence_pattern]
      @wizard_state[:recurrence_start_datetime] = params[:recurrence_start_datetime]
      # "Until" — a date. Older callers may still send the preset menu; both
      # resolve to one stored date so the rest of the wizard only knows dates.
      if @wizard_state[:recurrence_start_datetime].present?
        start = Time.zone.parse(@wizard_state[:recurrence_start_datetime]) rescue nil
        resolved = start && RecurrenceEndDate.resolve(start, end_date: params[:recurrence_end_date],
                                                             end_type: params[:recurrence_end_type],
                                                             custom: params[:recurrence_custom_end_date])
        @wizard_state[:recurrence_end_date] = resolved&.iso8601
      end
      # Optional cast call time, as minutes before each event's start.
      @wizard_state[:call_time_enabled] = params[:call_time_enabled].present?
      @wizard_state[:call_time_offset_minutes] = (params[:call_time_offset_minutes].presence || 60).to_i

      if @wizard_state[:event_frequency] == "single"
        if @wizard_state[:date_and_time].blank?
          flash.now[:alert] = "Please select a date and time"
          render :schedule, status: :unprocessable_content and return
        end
      else
        if @wizard_state[:recurrence_start_datetime].blank?
          flash.now[:alert] = "Please select a start date and time"
          render :schedule, status: :unprocessable_content and return
        end
        if @wizard_state[:recurrence_pattern].blank?
          flash.now[:alert] = "Please select a repeat pattern"
          render :schedule, status: :unprocessable_content and return
        end
        if @wizard_state[:recurrence_end_date].blank?
          flash.now[:alert] = "Please choose the date the series runs until"
          render :schedule, status: :unprocessable_content and return
        end
        if Date.parse(@wizard_state[:recurrence_end_date]) < Time.zone.parse(@wizard_state[:recurrence_start_datetime]).to_date
          flash.now[:alert] = "The series can't end before it starts"
          render :schedule, status: :unprocessable_content and return
        end
      end

      save_wizard_state
      redirect_to manage_shows_wizard_location_path(@production)
    end

    # Step 3: Location - Where is the event?
    def location
      @wizard_state[:is_online] ||= false
      @locations = Current.organization.locations.pickable(@wizard_state[:location_id]).includes(:location_spaces).order(:created_at)

      # Set default location if available
      if @wizard_state[:location_id].blank?
        default_location = Current.organization.locations.find_by(default: true)
        @wizard_state[:location_id] = default_location&.id
      end
    end

    def save_location
      where = params[:where].presence || (params[:is_online] == "true" ? "online" : "location")
      @wizard_state[:is_online] = where == "online"
      @wizard_state[:place_to_be_announced] = where == "announced"
      @wizard_state[:location_id] = params[:location_id]
      @wizard_state[:location_space_id] = params[:location_space_id]
      @wizard_state[:online_location_info] = params[:online_location_info]

      if where == "location" && @wizard_state[:location_id].blank?
        flash.now[:alert] = "Please select a location, mark it as online, or say it is to be announced"
        @locations = Current.organization.locations.pickable(@wizard_state[:location_id]).includes(:location_spaces).order(:created_at)
        render :location, status: :unprocessable_content and return
      end

      save_wizard_state
      redirect_to manage_shows_wizard_details_path(@production)
    end

    # Step 4: Details - Additional info
    def details
      # Pre-suggest the name rather than leaving it blank — an event gets named
      # when it's created, by the same rules every screen used to apply at
      # render time. Only when the key is absent: a name cleared on purpose
      # stays cleared.
      @wizard_state[:secondary_name] = suggested_show_name if @wizard_state[:secondary_name].nil?
    end

    def save_details
      @wizard_state[:secondary_name] = params[:secondary_name]
      @wizard_state[:casting_enabled] = params[:casting_enabled] == "1"
      @wizard_state[:public_profile_visible] = params[:public_profile_visible] == "1"

      save_wizard_state
      redirect_to manage_shows_wizard_review_path(@production)
    end

    # Step 5: Review - Confirm and create
    def review
      @location = @wizard_state[:location_id].present? ? Current.organization.locations.find_by(id: @wizard_state[:location_id]) : nil
      @location_space = @location && @wizard_state[:location_space_id].present? ? @location.location_spaces.find_by(id: @wizard_state[:location_space_id]) : nil
      @tickets = new_date_tickets
    end

    # The Tickets row's window: sell tickets for this date (or these dates)
    # or not. Kept with the rest of the wizard and stored when the date is
    # created. Only whoever can change Ticketing can choose.
    def save_tickets
      @wizard_state[:tickets_choice] = params[:tickets_choice].presence_in(NewDateTickets::CHOICES) if can_change_tickets?
      save_wizard_state
      redirect_to manage_shows_wizard_review_path(@production)
    end

    def create_show
      if wizard_event_limit_reached?
        redirect_to org_billing_tab_path, notice: event_limit_notice and return
      end

      if @wizard_state[:event_frequency] == "recurring"
        create_recurring_events
      else
        create_single_event
      end
    end

    def cancel
      clear_wizard_state
      redirect_to manage_production_shows_path(@production), notice: "Show creation cancelled"
    end

    private

    # The Tickets row (NewDateTickets): what the production's rule says for
    # this kind of event, and the manager's choice from the window.
    def new_date_tickets
      recurring = @wizard_state[:event_frequency] == "recurring"
      raw = recurring ? @wizard_state[:recurrence_start_datetime] : @wizard_state[:date_and_time]
      starts_at = raw.is_a?(String) ? (Time.zone.parse(raw) rescue nil) : raw
      NewDateTickets.new(production: @production, event_type: @wizard_state[:event_type], recurring: recurring,
                         starts_at: starts_at, choice: (@wizard_state[:tickets_choice] if can_change_tickets?))
    end

    def can_change_tickets?
      OrganizationAccess.allows?(Current.user, Current.organization, :ticketing, :manage)
    end

    # A production that sells only the dates it picks: the dates chosen in
    # the window are picked, and listed once they are.
    def pick_for_ticket_sales!(shows, tickets)
      return unless tickets.pick? && shows.any?

      shows.each { |show| tickets.setup.production_ticketing_shows.find_or_create_by!(show: show) }
      ProductionTicketingDatesJob.perform_later(tickets.setup.id)
    end

    # What we'd call an event of the kind this wizard is building.
    def suggested_show_name
      Show.suggested_name(production_name: @production.name,
                          event_type: @wizard_state[:event_type],
                          third_party: @production.type_third_party?)
    end

    # Free-plan monthly event cap, read from the wizard's collected state (the
    # concern's params-based helper doesn't apply here). The Show model
    # validation is the hard backstop; this gives a friendlier redirect.
    def wizard_event_limit_reached?
      return false if Current.organization.nil? || Current.organization.on_paid_plan?

      raw = @wizard_state[:recurrence_start_datetime].presence || @wizard_state[:date_and_time].presence
      return false if raw.blank?

      date = begin
        Time.zone.parse(raw.to_s)
      rescue ArgumentError
        nil
      end
      return false if date.nil?

      Current.organization.at_event_limit?(date)
    end

    # Call time for a created show: `offset` minutes before its start, or nil
    # when the manager didn't enable a separate call time.
    def wizard_call_time(date_and_time)
      return nil unless @wizard_state[:call_time_enabled]
      base = date_and_time.is_a?(String) ? (Time.zone.parse(date_and_time) rescue nil) : date_and_time
      return nil unless base
      base - (@wizard_state[:call_time_offset_minutes].presence || 60).to_i.minutes
    end

    # Its location and room, for a show that is at one.
    def wizard_place(key) = @wizard_state[:is_online] || @wizard_state[:place_to_be_announced] ? nil : @wizard_state[key]

    def create_single_event
      tickets = new_date_tickets
      @show = @production.shows.new(
        event_type: @wizard_state[:event_type],
        date_and_time: @wizard_state[:date_and_time],
        duration_minutes: @wizard_state[:duration_minutes],
        location_id: wizard_place(:location_id),
        location_space_id: wizard_place(:location_space_id),
        is_online: @wizard_state[:is_online],
        place_to_be_announced: @wizard_state[:place_to_be_announced] || false,
        online_location_info: @wizard_state[:online_location_info],
        secondary_name: @wizard_state[:secondary_name],
        casting_enabled: @wizard_state[:casting_enabled],
        public_profile_visible: @wizard_state[:public_profile_visible],
        call_time_enabled: @wizard_state[:call_time_enabled] || false,
        call_time: wizard_call_time(@wizard_state[:date_and_time]),
        # Its own answer from the Tickets row's window, set as it's made, so
        # the job that lists new dates reads it the first time.
        tickets_mode: tickets.tickets_mode
      )

      if @show.save
        pick_for_ticket_sales!([ @show ], tickets)
        clear_wizard_state
        redirect_to manage_production_shows_path(@production), notice: "Show was successfully created"
      else
        flash.now[:alert] = @show.errors.full_messages.join(", ")
        @location = @wizard_state[:location_id].present? ? Current.organization.locations.find_by(id: @wizard_state[:location_id]) : nil
        @location_space = @location && @wizard_state[:location_space_id].present? ? @location.location_spaces.find_by(id: @wizard_state[:location_space_id]) : nil
        @tickets = tickets
        render :review, status: :unprocessable_content
      end
    end

    def create_recurring_events
      start_datetime = Time.zone.parse(@wizard_state[:recurrence_start_datetime])
      pattern = @wizard_state[:recurrence_pattern]
      end_date = RecurrenceEndDate.parse(@wizard_state[:recurrence_end_date]) || RecurrenceEndDate.default_for(start_datetime)

      dates = generate_recurring_dates(start_datetime, pattern, end_date)
      created_count = 0

      # Generate a shared recurrence_group_id for all shows in this series
      recurrence_group_id = SecureRandom.uuid

      created = []
      tickets = new_date_tickets
      dates.each do |date|
        show = @production.shows.new(
          event_type: @wizard_state[:event_type],
          date_and_time: date,
          duration_minutes: @wizard_state[:duration_minutes],
          location_id: wizard_place(:location_id),
          location_space_id: wizard_place(:location_space_id),
          is_online: @wizard_state[:is_online],
          place_to_be_announced: @wizard_state[:place_to_be_announced] || false,
          online_location_info: @wizard_state[:online_location_info],
          secondary_name: @wizard_state[:secondary_name],
          casting_enabled: @wizard_state[:casting_enabled],
          public_profile_visible: @wizard_state[:public_profile_visible],
          recurrence_group_id: recurrence_group_id,
          recurrence_pattern: pattern,
          call_time_enabled: @wizard_state[:call_time_enabled] || false,
          call_time: wizard_call_time(date),
          tickets_mode: tickets.tickets_mode
        )
        if show.save
          created_count += 1
          created << show
        end
      end
      pick_for_ticket_sales!(created, tickets)

      clear_wizard_state
      redirect_to manage_production_shows_path(@production), notice: "#{created_count} recurring events were successfully created"
    end

    def generate_recurring_dates(start_datetime, pattern, end_date)
      # monthly_week is anchored to the start date itself: its weekday, and
      # which week of the month it falls in (day 29+ counts as "last", which
      # nth_weekday_of_month clamps in months that have no fifth).
      weekday = start_datetime.wday
      week_ordinal = ((start_datetime.day - 1) / 7) + 1

      dates = [ start_datetime ]
      current = start_datetime

      while current < end_date.end_of_day
        next_date = case pattern
        when "daily"
          current + 1.day
        when "weekly"
          current + 1.week
        when "biweekly"
          current + 2.weeks
        when "monthly_date"
          current + 1.month
        when "monthly_week"
          next_month = current.next_month
          nth_weekday_of_month(next_month.year, next_month.month, weekday, week_ordinal)
            .in_time_zone.change(hour: current.hour, min: current.min)
        else
          current + 1.week
        end

        break if next_date > end_date.end_of_day
        dates << next_date
        current = next_date
      end

      dates
    end

    def nth_weekday_of_month(year, month, wday, ordinal)
      first = Date.new(year, month, 1)
      first_occurrence = first + ((wday - first.wday + 7) % 7)
      if ordinal >= 5
        candidate = first_occurrence + 4.weeks
        candidate.month == month ? candidate : candidate - 1.week
      else
        first_occurrence + (ordinal - 1).weeks
      end
    end

    def set_production
      @production = Current.organization.productions.find(params[:production_id])
      sync_current_production(@production)
    end

    def load_wizard_state
      @wizard_state = Rails.cache.read(wizard_cache_key) || {}
      @wizard_state = @wizard_state.with_indifferent_access
    end

    def save_wizard_state
      Rails.cache.write(wizard_cache_key, @wizard_state.to_h, expires_in: 24.hours)
    end

    def clear_wizard_state
      Rails.cache.delete(wizard_cache_key)
    end

    def wizard_cache_key
      "show_wizard:#{Current.user.id}:#{@production.id}"
    end
  end
end
