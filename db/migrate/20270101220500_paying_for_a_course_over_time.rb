# frozen_string_literal: true

# 1.7, paying for a course over time (the plan's §7, Courses).
#
# Courses settings → Fees keeps the switch and what students can choose
# (any of "2", "4", "monthly") on the organization, beside its other course
# settings. A course chooses for itself on its own settings (course_setups),
# and a run with its own prices on the run; nil there is "what the level
# above allows".
class PayingForACourseOverTime < ActiveRecord::Migration[8.1]
  def change
    change_table :organizations, bulk: true do |t|
      t.boolean :course_pay_over_time, default: false, null: false
      t.string  :course_pay_over_time_choices, array: true, default: [], null: false
    end
    add_column :course_setups, :pay_over_time_choices, :string, array: true
    add_column :course_offerings, :pay_over_time_choices, :string, array: true
  end
end
