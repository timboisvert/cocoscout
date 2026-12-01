# frozen_string_literal: true

# Where a contract lives on the contractor's side: an organization of their
# own (Tim, 2026-11-30: "when we make a contract with someone, if they
# don't already have their own organization, we should create the
# organization for them"). The organization that wrote the contract never
# decides, and nothing is matched by name: the only fact used is which
# organizations the contractor's own sign-in runs.
#
#   they run none      one is made, named from the contractor record, and
#                      the contract is connected to it (arrive!)
#   they run some      they choose, on the connect pages; it connects at
#                      once (ContractConnections.request!)
#
# A contract sent for the contractor's signature gets its place first
# (place!), so it is read and signed in the organization; its dates arrive
# when it goes live.
#
# Called when a contract goes live, and by the pass that moves the
# contractors who were there before this (contractors:move_to_organizations).
class ContractLanding
  # The contract arrives by itself when there is nothing to choose: the
  # contractor signs in, runs no organization, and the contract is live and
  # not connected. Returns the connection, or nil when it didn't land.
  def self.arrive!(contract)
    placed = contract.connections.placed.first
    return ContractConnections.connect!(placed) if placed && contract.status_active?
    return nil unless lands_by_itself?(contract)

    user = ContractConnections.contractor_user(contract)
    ContractConnection.transaction do
      organization = made_organization_for(user, contract) || make_organization!(contract, user)
      ContractConnections.request!(contract: contract, user: user, organization: organization,
                                   new_production_name: contract.production&.name || contract.production_name)
    end
  end

  # The contract is out for the contractor's signature and isn't live yet:
  # when there is nothing to choose, it gets its place now, in the
  # organization made for them (made here if this is their first), with no
  # notice, so the card that says "Review & sign" is in the organization.
  # Its dates stay where they are until it goes live (arrive!). Someone who
  # runs an organization of their own chooses once it is live, as before.
  def self.place!(contract)
    user = ContractConnections.contractor_user(contract)
    return nil unless user.present? && contract.signing_out_for_signature? && !contract.status_active? && contract.connections.live.none?

    theirs = ContractConnections.managed_organization_ids(user) - [ contract.organization_id ]
    return nil unless theirs.empty? || made_organization_for(user, contract).present?

    ContractConnection.transaction do
      organization = made_organization_for(user, contract) || make_organization!(contract, user)
      ContractConnections.place!(contract: contract, user: user, organization: organization,
                                 new_production_name: contract.production&.name || contract.production_name)
    end
  end

  # Nothing to choose: the contractor signs in, the contract is live and
  # not connected, and the only organization they run, if any, is the one
  # that was made for them (their second contract joins their first there,
  # in a production of its own).
  def self.lands_by_itself?(contract)
    user = ContractConnections.contractor_user(contract)
    return false unless user.present? && contract.status_active? && contract.connections.live.none?

    theirs = ContractConnections.managed_organization_ids(user) - [ contract.organization_id ]
    theirs.empty? || made_organization_for(user, contract).present?
  end

  # The organization that was made for this person, when it's the only one
  # they run.
  def self.made_organization_for(user, contract)
    theirs = ContractConnections.managed_organization_ids(user) - [ contract.organization_id ]
    return nil unless theirs.one?

    Organization.where(id: theirs, owner_id: user.id).where.not(made_for_contractor_at: nil).first
  end

  # The organization, on the Producer plan, owned by the contractor. Its
  # name is the contractor record's (contractors.name), which the
  # contractor can change. It is made quietly: no new-organization notice.
  def self.make_organization!(contract, user)
    name = contract.contractor&.name.presence || contract.contractor_name
    organization = Organization.create!(name: name, owner: user, made_for_contractor_at: Time.current)
    OrganizationRole.create!(user: user, organization: organization, company_role: "manager")
    person = contract.contractor&.person
    organization.people << person if person && !organization.people.include?(person)
    organization
  end

  # A live contract of theirs that lives nowhere yet and that they've never
  # been asked about, when they run an organization it could go in. Their
  # next sign-in opens the connect pages for it, once (Tim, 2026-11-30: the
  # contractors who already ran an organization are "asked at their next
  # sign-in"). connect_offered_at marks that they've been asked, as the
  # offer notification does for a contract that goes live later.
  def self.unplaced_contract_for(user)
    return nil unless user

    Contract.where(status: "active", connect_offered_at: nil, connect_offer_dismissed_at: nil)
            .joins(:contractor).where(contractors: { person_id: user.people.select(:id) })
            .where.not(id: ContractConnection.live.select(:contract_id))
            .order(:created_at).detect { |contract| ContractConnections.can_request?(user, contract) }
  end

  # The organization to open in place of My Contracts: every contract this
  # person would see there lives in an organization they run (Tim,
  # 2026-11-30: "Nothing of the contract stays on My"). Returns the one
  # holding the contract that arrived last, or nil while any contract of
  # theirs lives nowhere, or in an organization they don't run (a person
  # added to someone else's contract).
  def self.home_for(user)
    return nil unless user

    contract_ids = Contract.visible_to(user).where("contracts.status != 'draft' OR contracts.signing_state = 'out_for_signature'").pluck(:id)
    managed = ContractConnections.managed_organization_ids(user)
    return nil if contract_ids.empty? || managed.empty?

    living = ContractConnection.where(contract_id: contract_ids, linked_organization_id: managed, status: %w[connected placed])
                               .order(created_at: :desc).pluck(:contract_id, :linked_organization_id)
    return nil unless living.map(&:first).uniq.size == contract_ids.size

    Organization.find_by(id: living.first.last)
  end

  # The organization made for this person that they haven't opened yet:
  # their next sign-in opens its first-visit page, once (Tim, 2026-11-30:
  # "They'll see it when they log in next").
  def self.unopened_organization_for(user)
    return nil unless user

    Organization.where(owner_id: user.id, first_opened_at: nil).where.not(made_for_contractor_at: nil).order(:made_for_contractor_at).first
  end
end
