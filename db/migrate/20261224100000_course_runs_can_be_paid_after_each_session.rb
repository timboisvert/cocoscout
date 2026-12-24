# frozen_string_literal: true

# When a run is paid out (Tim, 2026-12-24): after each session (the default), or
# when it is over. The course chooses and a run can differ. A run paid
# after each session is paid in parts, one payout each, so a run can hold
# more than one payout: the unique index goes, and each payout knows which
# part it is and how far through the run it reaches.
class CourseRunsCanBePaidAfterEachSession < ActiveRecord::Migration[8.1]
  def change
    add_column :course_setups, :payout_timing, :string, default: "each_session", null: false
    add_column :course_offerings, :payout_timing, :string

    add_column :course_offering_payouts, :part_number, :integer, default: 1, null: false
    add_column :course_offering_payouts, :earned_through_at, :datetime

    remove_index :course_offering_payouts, column: :course_offering_id, unique: true, name: "index_course_offering_payouts_on_course_offering_id"
    add_index :course_offering_payouts, %i[course_offering_id part_number], unique: true, name: "index_course_offering_payouts_on_run_and_part"
  end
end
