# frozen_string_literal: true

module Manage
  # An audition's Sessions (1.5.3, Tim 2026-12-19): the sessions listed
  # under Sessions in the audition's list, one chosen; its spots in the
  # middle; who to put in it in the right column. Everyone in person is a
  # grid of people against sessions. Putting someone in a session is an
  # invitation not yet sent: Notify sends it.
  class AuditionSessionsController < Manage::ManageController
    include AuditionPage

    before_action :ensure_sessions
    before_action :ensure_can_change_audition, except: %i[index everyone]
    before_action :set_session, only: %i[update destroy place unplace move]

    def index
      @sessions = sessions
      @session = @sessions.find { |s| s.id == params[:session].to_i } || @sessions.find { |s| s.start_at.future? } || @sessions.first
      @people = in_person_rows
      @sittings = @session ? @session.auditions.includes(auditionable: { profile_headshots: { image_attachment: :blob } }).order(:created_at).to_a : []
      @free = @people.reject { |row| row.audition }
      @list = params[:list] == "everyone" ? "everyone" : "free"
      # A person in the session, pressed: their card takes the right column.
      @card = @people.find { |row| row.person.id == params[:person].to_i && @sittings.any? { |s| s.auditionable_id == row.person.id } } if params[:person].present?
      @can_come = @session ? AuditionSessionAvailability.where(audition_session: @session, available_entity_type: "Person").to_h { |a| [ a.available_entity_id, a.status ] } : {}
      @notify = AuditionNotify.new(@audition) if can_change_audition?
    end

    def everyone
      @sessions = sessions
      @people = in_person_rows
      @in = Audition.where(audition_session_id: @sessions.map(&:id), auditionable_type: "Person").pluck(:auditionable_id, :audition_session_id).to_set
      @can_come = AuditionSessionAvailability.where(audition_session_id: @sessions.map(&:id), available_entity_type: "Person", status: :available)
                                             .pluck(:available_entity_id, :audition_session_id).to_set
      @notify = AuditionNotify.new(@audition) if can_change_audition?
    end

    # Add sessions: one, or a stretch of time split into sessions of so many
    # hours.
    def create
      location = Current.organization.locations.find_by(id: params[:location_id])
      date = Date.parse(params[:date].to_s) rescue nil
      starts = parse_time(date, params[:starts])
      ends = parse_time(date, params[:ends])
      unless location && starts && ends && ends > starts
        return redirect_to(manage_audition_sessions_path(@audition), alert: "Choose a date, a location, and a start before the end.", status: :see_other)
      end

      spots = params[:spots].to_i.positive? ? params[:spots].to_i : nil
      made = AuditionSessionTimes.split(starts, ends, hours: params[:split] == "one" ? nil : params[:hours].to_f).map do |from, to|
        @audition.audition_sessions.create!(start_at: from, end_at: to, location: location, maximum_auditionees: spots)
      end
      redirect_to manage_audition_sessions_path(@audition, session: made.first.id), notice: "#{helpers.pluralize(made.size, 'session')} added.", status: :see_other
    end

    def update
      date = Date.parse(params[:date].to_s) rescue nil
      starts = parse_time(date, params[:starts])
      ends = parse_time(date, params[:ends])
      changes = { maximum_auditionees: params[:spots].to_i.positive? ? params[:spots].to_i : nil }
      changes[:start_at] = starts if starts
      changes[:end_at] = ends if ends
      location = Current.organization.locations.find_by(id: params[:location_id])
      changes[:location] = location if location
      if @session.update(changes)
        redirect_to back_to_session, notice: "The session is saved.", status: :see_other
      else
        redirect_to back_to_session, alert: @session.errors.full_messages.to_sentence, status: :see_other
      end
    end

    def destroy
      @session.destroy!
      redirect_to manage_audition_sessions_path(@audition), notice: "The session is deleted, and the people in it are not in a session now.", status: :see_other
    end

    # Puts someone in this session: invited, not yet sent.
    def place
      request = @audition.audition_requests.active.find_by!(requestable_type: "Person", requestable_id: params[:person_id])
      if @session.full?
        return redirect_to(back_to_session, alert: "This session is full. Add a spot in its menu, or choose another session.", status: :see_other)
      end

      Audition.find_or_create_by!(audition_session: @session, audition_request: request, auditionable: request.requestable)
      redirect_to back_to_session, status: :see_other
    end

    def unplace
      sitting = @session.auditions.find_by!(auditionable_type: "Person", auditionable_id: params[:person_id])
      sitting.destroy!
      redirect_to back_to_session, notice: (sitting.invited_at ? "#{sitting.auditionable.name} is out of the session. They were invited, so let them know." : nil), status: :see_other
    end

    # Moves someone to another session: a new invitation to send.
    def move
      sitting = @session.auditions.find_by!(auditionable_type: "Person", auditionable_id: params[:person_id])
      to = @audition.audition_sessions.find(params[:to])
      return redirect_to(back_to_session, alert: "That session is full.", status: :see_other) if to.full?

      sitting.update!(audition_session: to, invited_at: nil, accepted_at: nil, declined_at: nil)
      redirect_to manage_audition_sessions_path(@audition, session: to.id), notice: "#{sitting.auditionable.name} is moved. Notify sends the new time.", status: :see_other
    end

    private

    def ensure_sessions
      redirect_to manage_audition_path(@audition) unless @audition.has_sessions?
    end

    def set_session
      @session = @audition.audition_sessions.find(params[:session_id])
    end

    def sessions
      @audition.audition_sessions.includes(:location, :auditions).order(:start_at).to_a
    end

    # Everyone auditioning in person, most yes votes first.
    def in_person_rows
      AuditionPeople.new(@audition).rows.select { |row| row.request.in_person? }
                    .sort_by { |row| [ -row.yes, -row.maybe, row.person.name.downcase ] }
    end

    def back_to_session
      return manage_audition_sessions_everyone_path(@audition) if params[:from] == "everyone"

      manage_audition_sessions_path(@audition, session: @session.id, list: params[:list].presence)
    end

    def parse_time(date, words)
      return unless date && words.present?

      Time.zone.parse("#{date.iso8601} #{words}")
    end
  end
end
