# frozen_string_literal: true

module PublicApi
  module V1
    # Courses: a run of classes sold as one registration (CourseOffering).
    class CoursesController < BaseController
      def index
        scope = courses.includes(:production, :offering_shows).with_rich_text_description
        scope = scope.where(status: params[:status]) if params[:status].present?
        scope = scope.where.not(status: %w[draft archived]) unless params[:status].present? || params[:include_drafts].to_s == "true"
        paginate(scope) { |course| Api::Presenters.course(course) }
      end

      def show
        render_one Api::Presenters.course(find_course)
      end

      # GET /v1/courses/:id/registrations
      def registrations
        scope = find_course.course_registrations.includes(:person, :user)
        scope = scope.where(status: params[:status].presence || %w[confirmed cancelled refunded])
        paginate(scope) { |registration| Api::Presenters.registration(registration) }
      end

      private

      def courses
        CourseOffering.joins(:production).where(productions: { organization_id: current_organization.id })
      end

      def find_course
        courses.find(params[:id])
      end
    end
  end
end
