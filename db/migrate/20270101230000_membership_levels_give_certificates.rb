# frozen_string_literal: true

# 1.7, §4: two more perks CocoScout does for a level's members. A gift
# certificate when they join and on each renewal, and tickets to bring a
# friend. Zero means the level doesn't give it.
class MembershipLevelsGiveCertificates < ActiveRecord::Migration[8.1]
  def change
    add_column :ticket_membership_levels, :certificate_cents, :integer, default: 0, null: false
    add_column :ticket_membership_levels, :guest_tickets, :integer, default: 0, null: false
  end
end
