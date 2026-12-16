# frozen_string_literal: true

# Someone who already has an organization sets up another with the same
# screens, so a setup is one per organization and no longer one per person.
class FirstSetupPerOrganization < ActiveRecord::Migration[8.1]
  def change
    remove_index :first_setups, :user_id, unique: true
    add_index :first_setups, :user_id
    remove_index :first_setups, :organization_id
    add_index :first_setups, :organization_id, unique: true
    # They closed Home's reminder to finish.
    add_column :first_setups, :reminder_closed_at, :datetime
  end
end
