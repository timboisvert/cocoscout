# frozen_string_literal: true

# Pay what you can for courses (Tim, 2026-12-19): Courses settings allow it
# (off for every organization), with the amounts students choose from; a
# course chooses its way and a run with its own prices can choose the
# other; a registration remembers whether its amount is chosen yet and
# whether the student covered the fees. price_cents holds the minimum.
class PayWhatYouCanForCourses < ActiveRecord::Migration[8.1]
  def change
    change_table :organizations, bulk: true do |t|
      t.boolean :course_pwyc_enabled, default: false, null: false
      t.integer :course_pwyc_amounts, array: true, default: [ 1000, 2000, 3000 ], null: false
      t.boolean :course_pwyc_another_amount, default: true, null: false
    end
    %i[course_setups course_offerings].each do |table|
      change_table table, bulk: true do |t|
        t.string :pricing, default: "fixed", null: false
        t.integer :pwyc_amounts, array: true
        t.boolean :pwyc_another_amount
      end
    end
    change_table :course_registrations, bulk: true do |t|
      t.boolean :pwyc_chosen
      t.boolean :pwyc_cover_fees
    end
  end
end
