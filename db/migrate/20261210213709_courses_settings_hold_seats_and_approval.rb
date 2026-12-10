# frozen_string_literal: true

# Seats and approval get a default in Courses settings, which a course can
# override (Tim, 2026-12-10: "those should be set at the global course
# settings ... And then one specific course should be able to override
# that"), the way fees and the waitlist already work. A course that has
# seats, hides the seats left, or approves registrations today keeps that as
# its own, so nothing changes until an organization sets a default.
class CoursesSettingsHoldSeatsAndApproval < ActiveRecord::Migration[8.1]
  def up
    change_table :organizations, bulk: true do |t|
      t.integer :course_capacity
      t.boolean :course_show_seats_left, null: false, default: true
      t.boolean :course_approval_required, null: false, default: false
    end
    change_table :course_setups, bulk: true do |t|
      t.boolean :own_seats, null: false, default: false
      t.boolean :own_approval, null: false, default: false
    end
    execute "UPDATE course_setups SET own_seats = TRUE WHERE capacity IS NOT NULL OR show_seats_left = FALSE"
    execute "UPDATE course_setups SET own_approval = TRUE WHERE approval_required = TRUE"
  end

  def down
    remove_columns :course_setups, :own_seats, :own_approval
    remove_columns :organizations, :course_capacity, :course_show_seats_left, :course_approval_required
  end
end
