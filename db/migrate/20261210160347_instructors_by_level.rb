# frozen_string_literal: true

# Instructors at three levels (Tim, 2026-12-10: "the instructor can be set
# on the course and then ... overridden on the run, and then each date of
# that run can be overridden"): the course's (course_instructors), a run's
# own (course_offerings.own_instructors, with the rows it always had in
# course_offering_instructors), and one date's (show_instructors), where
# each is an instructor or a guest instructor with what that date pays.
#
# A course that has runs takes its latest run's instructors, and a run that
# differs keeps its own: the rule its prices and spots took. Plain SQL and
# local classes only, so no app code runs here.
class InstructorsByLevel < ActiveRecord::Migration[8.1]
  class Run < ActiveRecord::Base
    self.table_name = "course_offerings"
  end

  class RunInstructor < ActiveRecord::Base
    self.table_name = "course_offering_instructors"
  end

  class CourseRow < ActiveRecord::Base
    self.table_name = "course_instructors"
  end

  def up
    create_table :course_instructors do |t|
      t.references :production, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.integer :position, null: false, default: 0
      t.string :payout_type, null: false, default: "none"
      t.decimal :payout_percentage, precision: 5, scale: 2
      t.integer :payout_cents
      t.timestamps
      t.index %i[production_id person_id], unique: true
    end

    create_table :show_instructors do |t|
      t.references :show, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.string :kind, null: false, default: "instructor"
      t.integer :pay_cents
      t.integer :position, null: false, default: 0
      t.timestamps
      t.index %i[show_id person_id], unique: true
    end

    add_column :course_offerings, :own_instructors, :boolean, null: false, default: false

    say_with_time "Each course takes its latest run's instructors" do
      now = Time.current
      Run.order(:production_id, created_at: :desc, id: :desc).group_by(&:production_id).each do |production_id, runs|
        rows = RunInstructor.where(course_offering_id: runs.map(&:id)).order(:position, :id).group_by(&:course_offering_id)
        key = ->(run) { (rows[run.id] || []).map { |r| [ r.person_id, r.payout_type, r.payout_percentage&.to_f, r.payout_cents ] } }
        latest = runs.first
        (rows[latest.id] || []).each_with_index do |row, position|
          CourseRow.create!(production_id: production_id, person_id: row.person_id, position: position, payout_type: row.payout_type,
                            payout_percentage: row.payout_percentage, payout_cents: row.payout_cents, created_at: now, updated_at: now)
        end
        differing = runs.drop(1).select { |run| key.call(run) != key.call(latest) }
        Run.where(id: differing.map(&:id)).update_all(own_instructors: true) if differing.any?
      end
    end
  end

  def down
    remove_column :course_offerings, :own_instructors
    drop_table :show_instructors
    drop_table :course_instructors
  end
end
