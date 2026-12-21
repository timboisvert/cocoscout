# frozen_string_literal: true

# The courses refresh (Tim, 2026-12-21). On the Producer plan the organization
# chooses how a course's instructors are paid: CocoScout pays them and takes
# $5.00 per person paid, once per person per month, from the course's held
# money, or the organization receives everything and pays them itself. Each
# $5.00 is a row here, so a person is never charged for twice in a month.
class ProducerOrganizationsChooseHowInstructorsArePaid < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :course_instructor_pay, :string, null: false, default: "self"

    create_table :course_instructor_pay_fees do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.references :course_offering_payout, foreign_key: true
      t.date :month, null: false
      t.integer :amount_cents, null: false
      t.timestamps
      t.index %i[organization_id person_id month], unique: true, name: "idx_course_instructor_pay_fees_once_per_month"
    end
  end
end
