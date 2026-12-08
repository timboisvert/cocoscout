# frozen_string_literal: true

class OrganizationRole < ApplicationRecord
  belongs_to :user
  belongs_to :organization
  belongs_to :person, optional: true

  validates :company_role, presence: true, inclusion: { in: %w[manager viewer member] }

  # Someone who now manages an organization can connect the contracts
  # they're the contractor on to it: they're notified once
  # (ContractConnections.offer!).
  after_commit :offer_manager_their_contracts, on: %i[create update], if: -> { company_role == "manager" && (saved_change_to_company_role? || saved_change_to_id?) }

  def offer_manager_their_contracts
    ContractConnections.offer_all_for(user)
  rescue StandardError => e
    Rails.logger.error("[OrganizationRole] #{id} offer to connect: #{e.class}: #{e.message}")
  end
  validates :user_id, uniqueness: { scope: :organization_id }

  # The one role a person could hold before they could hold several
  # (access_roles); left in the table for a later migration to drop.
  self.ignored_columns += %w[access_template]

  # Access by section (OrganizationAccess): a manager has everything and
  # carries no roles and no grid. Anyone else holds the roles ticked for
  # them, and the grid those roles give, or the grid as it was changed by
  # hand (grants). No roles and no grid is a plain viewer: the free
  # sections to read.
  def apply_access!(manager: false, roles: [], grants: nil)
    return update!(company_role: "manager", access_roles: [], module_grants: {}) if manager

    roles = OrganizationAccess.normalize_roles(roles)
    grid = if grants.present? then OrganizationAccess.normalize(grants)
    elsif roles.any? then OrganizationAccess.grants_for_roles(roles)
    else {}
    end
    # No roles, and the grid is only what a plain viewer reads anyway.
    grid = {} if roles.empty? && OrganizationAccess.full_grid(grid) == OrganizationAccess.viewer_grid
    update!(company_role: "viewer", access_roles: roles, module_grants: grid)
  end

  # True when their grid was changed by hand from what their roles give.
  def access_fine_tuned?
    return false if company_role == "manager" || module_grants.blank?
    # A grid with no role behind it was made by hand.
    return true if access_roles.blank?

    given = OrganizationAccess.grants_for_roles(access_roles)
    OrganizationAccess::MODULE_KEYS.any? { |key| (module_grants[key] || "none") != given[key] }
  end

  # What to call this person's access on the People page, one name each:
  # "Manager", or their roles, with "Custom" when the grid was changed by
  # hand.
  def access_labels
    return [ "Manager" ] if company_role == "manager"
    return [ "Viewer" ] if module_grants.blank?

    OrganizationAccess.role_labels(access_roles) + (access_fine_tuned? ? [ "Custom" ] : [])
  end

  def access_label
    access_labels.to_sentence
  end

  # Returns the person to display for this role
  # Uses the explicitly set person_id if available, otherwise falls back to user's primary person
  def display_person
    person || user.person
  end
end
