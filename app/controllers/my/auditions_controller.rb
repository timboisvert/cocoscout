# frozen_string_literal: true

module My
  class AuditionsController < ApplicationController
    def index
      @person = Current.user.person
      @people = Current.user.people.active.order(:created_at).to_a
      people_by_id = @people.index_by(&:id)

      # Store the auditions filter (upcoming/past) - always default to upcoming
      @auditions_filter = params[:auditions_filter].presence || "upcoming"

      # Handle entity filter - now uses person_ID format
      default_entities = @people.map { |p| "person_#{p.id}" }
      @entity_filter = params[:entity] ? params[:entity].split(",") : default_entities

      selected_person_ids = @people.select { |p| @entity_filter.include?("person_#{p.id}") }.map(&:id)

      # ========================================
      # SCHEDULED AUDITIONS (have audition session)
      # ========================================
      # Join via the session's cycle (every scheduled audition has a session; not
      # all have a request). Curated auditions show once invitations are finalized;
      # open sign-up bookings show immediately — the booking IS the audition.
      @auditions = if selected_person_ids.any?
                     Audition
                       .includes(:audition_session, :audition_request)
                       .joins(audition_session: :audition_cycle)
                       .where("audition_cycles.finalize_audition_invitations = ? OR audition_cycles.signup_mode = ?", true, "open")
                       .where(auditionable_type: "Person", auditionable_id: selected_person_ids)
                       .to_a
      else
                     []
      end

      # Apply time filter - filter out auditions without sessions first
      @auditions = @auditions.select { |a| a.audition_session.present? }

      case @auditions_filter
      when "past"
        @auditions = @auditions.select do |a|
          a.audition_session.start_at <= Time.current
        end.sort_by { |a| a.audition_session.start_at }.reverse
      else
        @auditions_filter = "upcoming"
        @auditions = @auditions.select do |a|
          a.audition_session.start_at >= Time.current
        end.sort_by { |a| a.audition_session.start_at }
      end

      # Build audition entities mapping for headshot display using preloaded data
      @audition_entities = {}
      @auditions.each do |audition|
        entities = []

        # Check if any person profile has this audition and is in entity filter
        if audition.auditionable_type == "Person" && selected_person_ids.include?(audition.auditionable_id)
          person = people_by_id[audition.auditionable_id]
          entities << { type: "person", entity: person } if person
        end

        @audition_entities[audition.id] = entities if entities.any?
      end

      # ========================================
      # AUDITION REQUESTS (pending, not yet scheduled)
      # ========================================
      @audition_requests = if selected_person_ids.any?
                             AuditionRequest
                               .active
                               .eager_load(audition_cycle: :production)
                               .where(requestable_type: "Person", requestable_id: selected_person_ids)
                               .to_a
      else
                             []
      end

      # Only show open audition requests (form reviewed, active)
      # Also filter out requests where casting was finalized more than 30 days ago
      thirty_days_ago = 30.days.ago
      @audition_requests = @audition_requests.select do |req|
        cycle = req.audition_cycle
        next false unless cycle.active && cycle.form_reviewed
        # Open sign-up bookings appear as actual (upcoming) auditions, not as
        # pending "requests" — don't list them here too.
        next false if cycle.signup_mode_open?
        next false if cycle.closes_at.present? && cycle.closes_at <= Time.current

        # If casting was finalized more than 30 days ago, don't show
        if cycle.casting_finalized_at.present? && cycle.casting_finalized_at < thirty_days_ago
          next false
        end

        true
      end

      # Sort by closes_at (soonest first)
      @audition_requests = @audition_requests.sort_by do |req|
        req.audition_cycle.closes_at || Time.new(9999)
      end

      # Build audition request entities mapping for headshot display
      @audition_request_entities = {}
      @audition_requests.each do |audition_request|
        entities = []

        if audition_request.requestable_type == "Person" && selected_person_ids.include?(audition_request.requestable_id)
          person = people_by_id[audition_request.requestable_id]
          entities << { type: "person", entity: person } if person
        end

        @audition_request_entities[audition_request.id] = entities if entities.any?
      end
    end

    def show
      @audition = find_audition
      unless @audition
        # A token can be all digits, so it lands here rather than on the redirect.
        return redirect_to submit_audition_request_path(params[:id]) if AuditionCycle.exists?(token: params[:id])

        return redirect_to my_auditions_path, alert: "Audition not found"
      end

      @session = @audition.audition_session
      @cycle = @audition.audition_request.audition_cycle
      @production = @cycle.production
      @auditionable = @audition.auditionable
    end

    def directory
      @cycles = AuditionCycle
        .currently_open
        .listed
        .includes(production: :organization)
        .order(created_at: :desc)

      @cycles_data = @cycles.map do |cycle|
        production = cycle.production
        organization = production.organization
        sessions = cycle.audition_sessions.order(:start_at).to_a
        upcoming_sessions = sessions.select { |s| s.start_at >= Time.current }

        location = sessions.detect { |s| s.location.present? }&.location

        # Format types
        formats = []
        formats << "In-Person" if cycle.accepts_in_person_auditions?
        formats << "Video" if cycle.accepts_video_submissions?

        {
          cycle: cycle,
          production: production,
          organization: organization,
          sessions: sessions,
          upcoming_sessions_count: upcoming_sessions.size,
          next_session: upcoming_sessions.first,
          location: location,
          formats: formats
        }
      end.compact
    end

    def accept
      @audition = find_audition
      return redirect_to my_auditions_path, alert: "Audition not found" unless @audition

      @audition.accept!
      redirect_to my_audition_path(@audition), notice: "You've confirmed your audition!"
    end

    def decline
      @audition = find_audition
      return redirect_to my_auditions_path, alert: "Audition not found" unless @audition

      @audition.decline!
      redirect_to my_audition_path(@audition), notice: "You've declined this audition."
    end

    private

    def find_audition
      # Find audition and verify user has access (owns the auditionable entity)
      audition = Audition.find_by(id: params[:id])
      return nil unless audition

      # Check if auditionable is a Person owned by current user
      if audition.auditionable_type == "Person"
        return audition if Current.user.people.where(id: audition.auditionable_id).exists?
      end

      nil
    end
  end
end
