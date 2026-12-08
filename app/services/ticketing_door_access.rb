# frozen_string_literal: true

# Who may work the door, and how much they may do there:
#   :manager    — org managers: everything at the door
#   :box_office — check in, sell and comp at the door, look up orders
#   :check_in   — scan, search and check people in
# Anyone else gets nil. Grants are made in Ticketing settings → Door access.
# A role on the organization's team (OrganizationAccess) with "Working the
# door" has one too: to manage is the box office, to view is check-in.
class TicketingDoorAccess
  LEVELS = %i[check_in box_office manager].freeze

  # A superadmin gets no door of their own (Tim, 2026-10-18): the door is
  # the organization's; support happens by impersonating someone on it.
  def self.level_for(user, organization)
    return nil unless user && organization
    return :manager if organization.manageable_by?(user)

    grant = organization.ticketing_access_grants.active.find_by(user_id: user.id)
    [ grant&.access_level&.to_sym, role_level(user, organization) ].compact.max_by { |level| LEVELS.index(level) }
  end

  # What a role on the team gives at the door.
  def self.role_level(user, organization)
    return nil unless OrganizationAccess.governed?(user, organization)

    case OrganizationAccess.level(user, organization, :door)
    when "manage" then :box_office
    when "view" then :check_in
    end
  end
  private_class_method :role_level

  def self.at_least?(level, needed)
    level && LEVELS.index(level) >= LEVELS.index(needed)
  end

  # Organizations whose door this user works, with ticketing switched on:
  # a door grant, a manager role, a role with the door, or their own. A superadmin's list is the
  # same (Tim, 2026-10-18: every organization on CocoScout showed up on his
  # door).
  def self.organizations_for(user)
    return [] unless user

    ids = TicketingAccessGrant.active.where(user_id: user.id).pluck(:organization_id) +
          user.organization_roles.where(company_role: "manager").pluck(:organization_id) +
          user.organization_roles.where(company_role: "viewer").where("module_grants ->> 'door' IN ('view', 'manage')").pluck(:organization_id) +
          Organization.where(owner_id: user.id).pluck(:id)
    Organization.joins(:ticketing_profile).where(ticketing_profiles: { enabled: true }).where(id: ids.uniq).order(:name).to_a
  end
end
