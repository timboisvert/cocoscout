# frozen_string_literal: true

class TeamInvitation < ApplicationRecord
  belongs_to :organization
  belongs_to :production, optional: true
  belongs_to :person, optional: true
  # An invitation onto a contract (a contract person, ContractPeopleAdder)
  # rather than onto a production's team.
  belongs_to :contract, optional: true
  # Who sent it (the inviting user's profile), named in the email.
  belongs_to :invited_by, class_name: "Person", foreign_key: "invited_by_person_id", optional: true

  normalizes :email, with: ->(e) { e.strip.downcase }

  validates :email, presence: true, format: { with: URI::MailTo::EMAIL_REGEXP, message: "must be a valid email address" }
  validates :token, presence: true, uniqueness: true
  validate :production_belongs_to_organization

  before_validation :generate_token, on: :create

  # Not yet accepted, onto the organization's team itself: not a
  # production's team, and not a contract (those show on the contract, and
  # accepting one never makes anyone part of the team).
  scope :pending_for_team, -> { where(accepted_at: nil, production_id: nil, contract_id: nil) }

  # An invitation onto the organization's own team says what the person
  # will do there: a manager (invitation_role "manager"), or the roles ticked
  # for them (access_roles, OrganizationAccess). Neither is a plain viewer.
  def manager_invite?
    !production_invite? && !contract_invite? && invitation_role == "manager"
  end

  def access_roles=(roles)
    super(OrganizationAccess.normalize_roles(roles))
  end

  # "Manager", or "Box office and Marketing"; nil for a plain viewer.
  def access_summary
    return "Manager" if manager_invite?

    OrganizationAccess.role_labels(access_roles).to_sentence.presence
  end

  # Gives the person what the invitation says, on their role in the
  # organization. Never takes anything away: a manager stays a manager, and
  # roles they already hold are kept.
  def apply_access_to!(organization_role)
    return if organization_role.company_role == "manager"
    return organization_role.apply_access!(manager: true) if manager_invite?

    roles = organization_role.access_roles | access_roles
    return organization_role.update!(company_role: "viewer") if roles.empty? || (roles - organization_role.access_roles).empty?

    organization_role.apply_access!(roles: roles, grants: merged_grants(organization_role, roles))
  end

  def generate_token
    self.token ||= SecureRandom.hex(20)
  end

  def production_invite?
    production_id.present?
  end

  def contract_invite?
    contract_id.present?
  end

  private

  # Someone whose grid was changed by hand keeps every line at least where
  # it was; otherwise the grid is simply what the roles give.
  def merged_grants(organization_role, roles)
    return nil unless organization_role.access_fine_tuned?

    rank = OrganizationAccess::LEVEL_RANK
    OrganizationAccess.grants_for_roles(roles).merge(organization_role.module_grants) { |_key, a, b| rank[a] >= rank[b] ? a : b }
  end

  def production_belongs_to_organization
    return unless production_id.present? && organization_id.present?
    unless production.organization_id == organization_id
      errors.add(:production, "must belong to the same organization")
    end
  end
end
