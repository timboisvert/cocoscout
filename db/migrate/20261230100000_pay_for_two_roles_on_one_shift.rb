# frozen_string_literal: true

# Pay when someone works two roles on one shift (ShiftPay): the
# organization's rule, and a shift's own choice when the scheduler
# changes it (nil while the shift goes by the rule).
class PayForTwoRolesOnOneShift < ActiveRecord::Migration[8.1]
  def change
    add_column :organizations, :two_roles_pay, :string, null: false, default: "higher_tips"
    add_column :shifts, :pay_choice, :jsonb
  end
end
