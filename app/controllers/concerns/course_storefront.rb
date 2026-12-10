# frozen_string_literal: true

# The public course pages (My::CourseRegistrationsController and
# My::CourseCheckoutsController): the storefront's layout, the course by its
# short code, and the account a student keeps.
module CourseStorefront
  extend ActiveSupport::Concern

  included do
    skip_before_action :show_my_sidebar
    layout "storefront"
    before_action :load_course_offering
    before_action :set_storefront
  end

  private

  def load_course_offering
    @course_offering = CourseOffering.find_by!(short_code: params[:code].to_s.upcase)
  rescue ActiveRecord::RecordNotFound
    redirect_to root_path, alert: "Course not found."
  end

  def set_storefront
    @production = @course_offering.production
    @storefront_organization = @production.organization
    @storefront_sold_line = "Classes by #{@storefront_organization.name}"
    @storefront_brand = "Class registration by CocoScout"
  end

  # A run that isn't open lands on its course's own page, which stays up
  # between runs (a canceled run keeps its own page, which says so).
  def ensure_course_is_open
    return if @course_offering.open?
    return redirect_to(my_course_inactive_path(code: @course_offering.short_code), status: :see_other) if @course_offering.cancelled?

    redirect_to course_page_path(key: @production.public_key), status: :see_other
  end

  # This visitor's place from the waitlist, if they have one for this run: a
  # seat held for them, or a head start (CourseWaitlist.entry_for).
  def course_place
    @course_place ||= CourseWaitlist.entry_for(@course_offering, user: (Current.user if authenticated?), token: session[:course_place_token])
  end

  def ensure_user_is_signed_in
    return if authenticated?

    redirect_to my_course_entry_path(code: @course_offering.short_code), status: :see_other
  end
end
