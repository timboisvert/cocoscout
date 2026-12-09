# frozen_string_literal: true

# A full run's waitlist and a course's next run list (CourseWaitlistEntry,
# CourseWaitlist): one row per person waiting, by name and email. Courses
# settings decide whether a full run takes a waitlist, whether a returned
# spot is offered in line or by hand, and how long an offer holds it; a
# course can have its own. A run opened to its course's list first has a
# head start that ends at head_start_until.
#
# Seeds the emails' words (CourseTemplates reads content_templates only,
# which is far older than this).
class CourseWaitlists < ActiveRecord::Migration[8.1]
  def change
    create_table :course_waitlist_entries do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :production, null: false, foreign_key: true
      t.references :course_offering, foreign_key: true
      t.references :course_registration, foreign_key: true
      t.string :name, null: false
      t.string :email, null: false
      t.string :token, null: false
      t.string :status, null: false, default: "waiting"
      t.integer :position, null: false, default: 0
      t.datetime :offered_at
      t.datetime :offer_expires_at
      t.timestamps
      t.index :token, unique: true
      t.index %i[production_id course_offering_id status], name: "index_course_waitlist_entries_on_line"
    end

    add_column :organizations, :course_waitlist, :boolean, null: false, default: true
    add_column :organizations, :course_waitlist_offers, :string, null: false, default: "in_line"
    add_column :organizations, :course_waitlist_hold_hours, :integer, null: false, default: 24
    add_column :course_setups, :waitlist, :boolean
    add_column :course_setups, :waitlist_offers, :string
    add_column :course_setups, :waitlist_hold_hours, :integer
    add_column :course_offerings, :head_start_until, :datetime

    reversible do |dir|
      dir.up { CourseTemplates.ensure!(keys: CourseTemplates::WAITLIST_KEYS) }
    end
  end
end
