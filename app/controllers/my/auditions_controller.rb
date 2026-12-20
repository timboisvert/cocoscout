# frozen_string_literal: true

module My
  class AuditionsController < ApplicationController
    # My Auditions (Tim's drawing P-my-auditions-phone): one list, "Coming up
    # and recent": each audition they were invited to or booked, and each
    # audition request still waiting or decided lately, with where it stands.
    # What was decided shows only once they've been notified of it.
    def index
      @people = Current.user.people.active.order(:created_at).to_a
      person_ids = @people.map(&:id)
      @earlier = params[:auditions_filter] == "past"
      @rows = MyAuditionRows.new(person_ids, earlier: @earlier).rows
    end

    def show
      @audition = find_audition
      unless @audition
        # A token can be all digits, so it lands here rather than on the redirect.
        return redirect_to submit_audition_request_path(params[:id]) if AuditionCycle.exists?(token: params[:id])

        return redirect_to my_auditions_path, alert: "Audition not found"
      end

      @session = @audition.audition_session
      @cycle = @session.audition_cycle
      @people = Current.user.people.active.order(:created_at).to_a
      @row = MyAuditionRows.row_for_audition(@audition)
    end

    def directory
      @cycles = AuditionCycle
        .currently_open
        .listed
        .where.not(token: nil)
        .includes(:organization, :production)
        .order(created_at: :desc)

      @cycles_data = @cycles.map do |cycle|
        production = cycle.production
        organization = cycle.organization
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
      redirect_to my_auditions_path, notice: "You're going to your audition."
    end

    def decline
      @audition = find_audition
      return redirect_to my_auditions_path, alert: "Audition not found" unless @audition

      @audition.decline!
      redirect_to my_auditions_path, notice: "You can't make this audition."
    end

    # Someone who chose their own session gives their place up (Tim,
    # 2026-12-19: "Yes, let them cancel"), until the session starts. Their
    # audition request stays, so they can choose another time while the
    # form is open.
    def cancel
      @audition = find_audition
      return redirect_to my_auditions_path, alert: "Audition not found" unless @audition

      cycle = @audition.audition_session.audition_cycle
      unless cycle.auditions_by_self_booked? && @audition.audition_session.start_at > Time.current
        return redirect_to my_auditions_path, alert: "This session can't be canceled here. Email the team instead."
      end

      person = @audition.auditionable
      session = @audition.audition_session
      @audition.destroy!
      AuditionSessionCanceledNotice.deliver(person: person, session: session)
      notice = cycle.editable_by_talent? ? "Your session is canceled. You can choose another time from your audition request." : "Your session is canceled."
      redirect_to my_auditions_path, notice: notice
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
