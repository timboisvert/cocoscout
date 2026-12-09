# frozen_string_literal: true

# A full run's waitlist is off until an organization enables it in Courses
# settings; offered in line is how it works once it is on (Tim, 2026-12-09:
# "I want 'offered in line' to be the default model for waitlists. but each
# organization's wait list needs to be enabled before they actually work").
# No organization has chosen yet: the setting arrived with this release.
class CourseWaitlistsStartOff < ActiveRecord::Migration[8.1]
  def up
    change_column_default :organizations, :course_waitlist, from: true, to: false
    execute "UPDATE organizations SET course_waitlist = FALSE"
  end

  def down
    change_column_default :organizations, :course_waitlist, from: false, to: true
  end
end
