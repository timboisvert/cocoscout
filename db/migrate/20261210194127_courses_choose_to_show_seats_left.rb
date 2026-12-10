# frozen_string_literal: true

# A course chooses whether students are shown how many seats are left
# (Tim, 2026-12-10: "it needs to be a config about whether they show the
# number of seats left or not"). Shown unless it is switched off, as it was.
class CoursesChooseToShowSeatsLeft < ActiveRecord::Migration[8.1]
  def change
    add_column :course_setups, :show_seats_left, :boolean, null: false, default: true
  end
end
