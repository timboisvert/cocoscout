# frozen_string_literal: true

# One of the organization's own perks, checked off on one level.
class TicketMembershipLevelPerk < ApplicationRecord
  belongs_to :level, class_name: "TicketMembershipLevel", foreign_key: :ticket_membership_level_id, inverse_of: :level_perks
  belongs_to :perk, class_name: "TicketMembershipPerk", foreign_key: :ticket_membership_perk_id, inverse_of: :level_perks
end
