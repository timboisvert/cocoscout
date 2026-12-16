# frozen_string_literal: true

# New emails a rep writes in the sales inbox itself, counted by day so the
# week's limit includes them, and the words of the two sales reminders.
class CountHandSentSalesEmails < ActiveRecord::Migration[8.1]
  def up
    add_column :sales_reps, :hand_sent, :jsonb, null: false, default: {}
    SuperadminTemplates.ensure!(keys: %w[superadmin_sales_prime superadmin_sales_week])
  end

  def down
    ContentTemplate.where(key: %w[superadmin_sales_prime superadmin_sales_week]).delete_all
    remove_column :sales_reps, :hand_sent
  end
end
