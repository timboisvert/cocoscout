# frozen_string_literal: true

module Manage
  # One date's own instructors, in place of its run's (CourseInstructors):
  # the week a guest instructor covers. Each is an instructor or a guest
  # instructor, with what that date pays them. They are the Instructors tab
  # of the session's settings, a modal on the run's Sessions list
  # (course_sessions/_modal); each change answers with a stream that redraws
  # the tab in place.
  class SessionInstructorsController < Manage::ManageController
    before_action :ensure_user_is_manager, except: :show
    before_action :set_session

    # The modal lives on the run's Sessions list: a link here opens it there.
    def show
      redirect_to manage_edit_course_offering_path(@course_offering, tab: 2, session: @show.id, part: "instructors")
    end

    def create
      # An instructor can be anyone on CocoScout, found by the People Picker
      # (PersonSearch); teaching here makes them one of the organization's people.
      person = Person.find_by(id: params[:person_id]) # rubocop:disable CocoScout/UnscopedFind -- the picker searches all of CocoScout, as the run's instructor picker does
      return back(alert: "Choose a person to add.") unless person

      CourseInstructors.add_to_session!(@show, person, kind: kind, pay_cents: pay_cents)
      back(notice: "#{person.name} teaches #{date_words} as #{kind == 'guest' ? 'a guest instructor' : 'an instructor'}.")
    end

    def update
      row = @show.show_instructors.find_by!(person_id: params[:person_id])
      CourseInstructors.add_to_session!(@show, row.person, kind: kind, pay_cents: pay_cents)
      back(notice: "Saved.")
    end

    def destroy
      row = @show.show_instructors.find_by!(person_id: params[:person_id])
      CourseInstructors.remove_from_session!(@show, row.person_id)
      back(notice: @show.show_instructors.exists? ? "#{row.person.name} no longer teaches #{date_words}." : "#{date_words.upcase_first} uses this run's instructors again.")
    end

    # Back to the run's instructors.
    def clear
      CourseInstructors.clear_session!(@show)
      back(notice: "#{date_words.upcase_first} uses this run's instructors again.")
    end

    private

    # A class date of one of this organization's course runs.
    def set_session
      @show = Show.joins(:production).where(productions: { organization_id: Current.organization.id, production_type: "course" })
                  .where(production_id: Current.user.accessible_productions.select(:id)).where.not(course_offering_id: nil).find(params[:show_id])
      @course_offering = @show.course_offering
      @production = @show.production
    end

    def kind = params[:kind].to_s.presence_in(ShowInstructor::KINDS.keys) || "guest"

    def pay_cents
      dollars = params[:pay_dollars].to_s.strip
      dollars.present? && dollars.to_f.positive? ? (dollars.to_f * 100).round : nil
    end

    def date_words
      @show.date_and_time.in_time_zone(CoursePrices.zone(Current.organization)).strftime("%A, %B %-d")
    end

    def back(notice: nil, alert: nil)
      @show.show_instructors.reset
      respond_to do |format|
        format.turbo_stream do
          @notice = notice
          @alert = alert
          render :change
        end
        format.html { redirect_to manage_edit_course_offering_path(@course_offering, tab: 2, session: @show.id, part: "instructors"), notice: notice, alert: alert }
      end
    end
  end
end
