# frozen_string_literal: true

# A course can approve each registration before the student is charged
# (Tim, 2026-12-10: "they sign up, they pay, and then if it's approved, then
# they get charged"). The student's card is saved when they request a spot
# (a registration that is "requested"), and charged when someone on the
# team approves it; a request that is turned down is "declined" and nothing
# is charged. A declined request doesn't stop the person requesting again.
class CourseRegistrationApproval < ActiveRecord::Migration[8.1]
  ACTIVE_INDEX = "idx_course_registrations_active_unique"

  def up
    add_column :course_setups, :approval_required, :boolean, null: false, default: false

    change_table :course_registrations, bulk: true do |t|
      t.string :stripe_customer_id
      t.string :stripe_setup_intent_id
      t.string :stripe_payment_method_id
      t.datetime :requested_at
      t.datetime :approved_at
      t.datetime :declined_at
      t.bigint :decided_by_id
    end

    remove_index :course_registrations, name: ACTIVE_INDEX
    add_index :course_registrations, %i[course_offering_id person_id], unique: true, name: ACTIVE_INDEX,
              where: "status NOT IN ('cancelled', 'refunded', 'expired', 'declined')"

    # The three emails and the team's notice (content_templates is long made).
    CourseTemplates.ensure!(keys: CourseTemplates::APPROVAL_KEYS)
  end

  def down
    remove_index :course_registrations, name: ACTIVE_INDEX
    add_index :course_registrations, %i[course_offering_id person_id], unique: true, name: ACTIVE_INDEX,
              where: "status NOT IN ('cancelled', 'refunded', 'expired')"
    change_table :course_registrations, bulk: true do |t|
      t.remove :stripe_customer_id, :stripe_setup_intent_id, :stripe_payment_method_id, :requested_at, :approved_at, :declined_at, :decided_by_id
    end
    remove_column :course_setups, :approval_required
  end
end
