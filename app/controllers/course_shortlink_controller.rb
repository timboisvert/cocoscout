# frozen_string_literal: true

class CourseShortlinkController < ApplicationController
  allow_unauthenticated_access

  def show
    course_offering = CourseOffering.find_by!(short_code: params[:code].upcase)
    # A run that isn't open lands on its course's page, which stays up.
    return redirect_to(course_page_path(key: course_offering.production.public_key)) unless course_offering.open?

    redirect_to my_course_entry_path(params[:code]), allow_other_host: false
  end
end
