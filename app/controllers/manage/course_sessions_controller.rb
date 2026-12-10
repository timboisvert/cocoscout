# frozen_string_literal: true

module Manage
  # One session of a course run: its day, start, length, place, and the name
  # students see beside it. They are the Details tab of the session's
  # settings, a modal on the run's Sessions list (course_sessions/_modal;
  # Tim, 2026-12-10: "those are settings for a date within a run ... pop
  # that up with a modal"). Who teaches it is the modal's other tab
  # (SessionInstructorsController).
  #
  # A save that moves a session after students registered sends nothing by
  # itself: CourseSessionChange notices who registered with something else,
  # and the Sessions list offers the email to review.
  class CourseSessionsController < Manage::ManageController
    before_action :ensure_user_is_manager
    before_action :set_session

    def update
      attrs = {}
      # A date that follows another organization's contract takes its name
      # from the contract, as its own page has it.
      attrs[:secondary_name] = params[:name].to_s.squish.presence unless @show.follows_contract?
      unless CourseSessionDates.locked?(@course_offering, @show)
        problem = when_and_where(attrs)
        return failed(problem) if problem
      end

      if @show.update(attrs)
        redirect_to manage_edit_course_offering_path(@course_offering, tab: 2), notice: saved_words, status: :see_other
      else
        failed(@show.errors.full_messages.to_sentence)
      end
    end

    private

    # A class date of one of this organization's course runs.
    def set_session
      @show = Show.joins(:production).where(productions: { organization_id: Current.organization.id, production_type: "course" })
                  .where(production_id: Current.user.accessible_productions.select(:id)).where.not(course_offering_id: nil).find(params[:show_id])
      @course_offering = @show.course_offering
      @production = @show.production
    end

    # The day, the start, how long it runs, and the place, read into attrs.
    # Answers what is wrong, in words, or nil.
    def when_and_where(attrs)
      zone = CoursePrices.zone(Current.organization)
      day = begin
        Date.iso8601(params[:day].to_s)
      rescue ArgumentError
        nil
      end
      clock = params[:starts].to_s[/\A([01]?\d|2[0-3]):[0-5]\d/]
      return "Enter the day this session is held and the time it starts." unless day && clock

      attrs[:date_and_time] = zone.parse("#{day.iso8601} #{clock}")
      minutes = params[:duration_minutes].to_i
      attrs[:duration_minutes] = minutes if minutes.positive?

      if ActiveModel::Type::Boolean.new.cast(params[:is_online])
        attrs.merge!(is_online: true, online_location_info: params[:online_location_info].to_s.strip.presence)
      else
        location = Current.organization.locations.find_by(id: params[:location_id])
        return "Choose the location this session is held at." unless location

        attrs.merge!(is_online: false, location_id: location.id,
                     location_space_id: location.location_spaces.find_by(id: params[:location_space_id])&.id)
      end
      nil
    end

    def saved_words
      waiting = CourseSessionChange.pending?(@course_offering) ? CourseSessionChange.registrations(@course_offering).size : 0
      return "Saved." if waiting.zero?

      "Saved. #{helpers.pluralize(waiting, 'student')} registered before a session changed. Review the email to them below; nothing is sent until you send it."
    end

    # What was entered stays in the modal, with what is wrong above it.
    def failed(words)
      @show.restore_attributes
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.update("session-details-#{@show.id}", partial: "manage/course_sessions/details",
                                                   locals: { show: @show, run: @course_offering, production: @production, alert: words, entered: params }),
                 status: :unprocessable_content
        end
        format.html { redirect_to manage_edit_course_offering_path(@course_offering, tab: 2, session: @show.id), alert: words }
      end
    end
  end
end
