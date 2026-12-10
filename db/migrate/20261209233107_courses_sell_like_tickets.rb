# frozen_string_literal: true

# A course registration is priced like a ticket order of one (Tim,
# 2026-12-09: "every registration in a course is a ticket. That's it. Fifty
# cent fee"): 50 cents and card processing at cost, paid by the student on
# top or absorbed by the organization. Every organization starts with the
# student paying on top (Tim, the same day: "Students pay on top").
#
# A registration keeps what a ticket order keeps. cocoscout_fee_cents stays
# what the organization gave up out of the price, as it was under the 10%,
# so every statement that subtracts it still adds up.
#
# The fee waiver codes are retired (Tim, the same day: "retire the system
# for doing fee waiver codes entirely"). A waived run's past registrations
# keep their numbers: one whose code left card processing with the
# organization now carries that processing as its own fee, which is what
# its statements already subtracted. SQL only, so nothing here reads app code.
class CoursesSellLikeTickets < ActiveRecord::Migration[8.1]
  def up
    add_column :organizations, :course_fee_mode, :string, default: "buyer", null: false
    add_column :course_offerings, :fee_mode, :string
    add_column :course_registrations, :fee_mode, :string
    add_column :course_registrations, :platform_fee_cents, :integer, default: 0, null: false
    add_column :course_registrations, :processing_cents, :integer, default: 0, null: false
    add_column :course_registrations, :buyer_fee_cents, :integer, default: 0, null: false
    # What the student got back on a refund ("Keep the fees" gives back less
    # than they paid).
    add_column :course_registrations, :refunded_cents, :integer

    execute <<~SQL.squish
      UPDATE course_registrations
      SET cocoscout_fee_cents = COALESCE(course_registrations.stripe_fee_cents, 0)
      FROM course_offerings
      JOIN feature_credit_redemptions ON feature_credit_redemptions.id = course_offerings.feature_credit_redemption_id
      JOIN feature_credits ON feature_credits.id = feature_credit_redemptions.feature_credit_id
      WHERE course_offerings.id = course_registrations.course_offering_id
        AND feature_credits.coverage_type = 'platform_only'
    SQL
  end

  def down
    remove_column :course_registrations, :refunded_cents
    remove_column :course_registrations, :buyer_fee_cents
    remove_column :course_registrations, :processing_cents
    remove_column :course_registrations, :platform_fee_cents
    remove_column :course_registrations, :fee_mode
    remove_column :course_offerings, :fee_mode
    remove_column :organizations, :course_fee_mode
  end
end
