# frozen_string_literal: true

module Manage
  # The window that starts a course or another run of one (NewCourseRun),
  # in place of the six-step set-up. It makes a draft and goes to the
  # draft's page.
  class CourseStartsController < ManageController
    before_action :ensure_user_is_global_manager

    def new
      @window = NewCourseRun.new(Current.user, Current.organization, course_id: params[:course_id])
    end

    def create
      @window = NewCourseRun.new(Current.user, Current.organization)
      run = @window.create(start_params)
      if run
        redirect_to manage_course_offering_path(run), notice: "#{run.title} is a draft. Nobody can register until you open registration."
      else
        render :new, status: :unprocessable_content
      end
    end

    private

    def start_params
      params.fetch(:course_run, {}).permit(:course, :title, :source, :contract_id, :instructor_id, :instructor_on_team, :pay, :pay_share, :pay_amount,
                                           :starts_on, :starts_at, :sessions, :minutes, :location_id, :pricing, :price, :seats, show_ids: [])
    end
  end
end
