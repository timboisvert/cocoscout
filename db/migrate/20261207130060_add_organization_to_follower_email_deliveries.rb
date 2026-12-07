# frozen_string_literal: true

# A copy of The Scouting Report goes to a person, once, and is written for
# one of the organizations they run (its name, its numbers, its buttons).
# The copy keeps which one, so an issue's opens and clicks can be counted
# by organization (newsletters plan, step 5).
class AddOrganizationToFollowerEmailDeliveries < ActiveRecord::Migration[8.1]
  def change
    add_reference :follower_email_deliveries, :organization, null: true, index: true
  end
end
