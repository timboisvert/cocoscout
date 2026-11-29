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

      # POST /v1/courses/:id/checkouts: where a student registers and pays.
      # Students keep a CocoScout account, so registering happens on
      # CocoScout's page, signed in; this gives the link and whether it's open.
      def checkout
        course = find_course
        open = course.accepting_registrations?
        render_one({ course_id: course.id, accepting_registrations: open, spots_left: course.spots_remaining,
                     reason: open ? nil : course.registration_closed_reason,
                     url: course.short_code.present? ? Api::Presenters.url(:course_shortlink_url, code: course.short_code) : nil })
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
