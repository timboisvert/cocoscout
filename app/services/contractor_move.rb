# frozen_string_literal: true

# Moving the contractors who were here before contracts landed by
# themselves (Tim, 2026-11-30: "how would we migrate everybody who's there
# into their own organization so that we can make it as if we had done it
# this way from the beginning"). For every live contract, what happens to it:
#
#   makes     the contractor runs no organization: one is made for them and
#             the contract connected to it (ContractLanding), with no notice
#   joins     a later contract of someone whose organization this pass made
#   chooses   the contractor runs an organization of their own: nothing is
#             done for them; they choose on the connect pages
#   connected already connected: nothing to do
#   waits     the contractor has no sign-in yet
#
# The people added to each connected contract (ContractPerson) become
# viewers of the production its dates are in. The pass only adds: it
# changes no contract, payment or sale. `plan` writes nothing; `run!`
# does it, skipping the contractor ids in `hold_back`.
class ContractorMove
  Row = Struct.new(:contract, :contractor_name, :runs, :outcome, :organization_name, :production_name, :dates_ahead, :people, keyword_init: true)
  Result = Struct.new(:rows, :organizations_made, :contracts_connected, :viewers_added, :failures, keyword_init: true)

  def self.plan = new.plan

  def self.run!(hold_back: []) = new(hold_back: hold_back).run!

  def initialize(hold_back: [])
    @hold_back = Array(hold_back).map(&:to_i)
  end

  def plan
    made_for = {}
    contracts.map do |contract|
      user = ContractConnections.contractor_user(contract)
      live = contract.connections.live.includes(:linked_organization, :linked_production).first
      runs = user ? Organization.where(id: ContractConnections.managed_organization_ids(user) - [ contract.organization_id ]).order(:name).to_a : []
      outcome, organization_name = if live
        [ :connected, live.linked_organization.name ]
      elsif user.nil?
        [ :waits, nil ]
      elsif runs.empty? || made_for[user.id]
        name = made_for[user.id] || contract.contractor&.name.presence || contract.contractor_name
        first = made_for[user.id].nil?
        made_for[user.id] = name
        [ (first ? :makes : :joins), name ]
      elsif ContractLanding.lands_by_itself?(contract)
        [ :joins, runs.first.name ]
      else
        [ :chooses, runs.map(&:name).to_sentence ]
      end
      Row.new(contract: contract, contractor_name: contract.contractor&.name || contract.contractor_name,
              runs: runs.map { |organization| "#{organization.name} (#{organization.on_paid_plan? ? 'Pro' : 'Producer'})" },
              outcome: outcome, organization_name: organization_name,
              production_name: live&.linked_production&.name || contract.production&.name || contract.production_name,
              dates_ahead: LinkedDates.contract_shows(contract).where(canceled: false).where("shows.date_and_time > ?", Time.current).count,
              people: ContractPerson.where(contract_id: contract.id).count)
    end
  end

  def run!
    result = Result.new(rows: plan, organizations_made: 0, contracts_connected: 0, viewers_added: 0, failures: [])
    result.rows.each do |row|
      next if @hold_back.include?(row.contract.contractor_id)

      if row.outcome.in?(%i[makes joins])
        before = Organization.count
        connection = ContractLanding.arrive!(row.contract.reload)
        result.organizations_made += Organization.count - before
        result.contracts_connected += 1 if connection&.connected?
      end
      result.viewers_added += add_viewers!(row.contract)
    rescue StandardError => e
      result.failures << "contract #{row.contract.id} (#{row.contractor_name}): #{e.class}: #{e.message}"
    end
    result
  end

  private

  # Live contracts with a contractor, oldest first, so a contractor's first
  # contract is the one that names their organization.
  def contracts
    Contract.where(status: "active").where.not(contractor_id: nil)
            .includes(:organization, :production, contractor: { person: :user }).order(:created_at)
  end

  # The people the contractor added to the contract become viewers of the
  # production its dates are in (Tim, 2026-11-30: "Viewers in the
  # contractor's organization"). Someone with no sign-in can't be one yet.
  def add_viewers!(contract)
    connection = contract.connections.connected.includes(:linked_production).first
    production = connection&.linked_production
    return 0 unless production

    added = 0
    ContractPerson.where(contract_id: contract.id).includes(person: :user).find_each do |contract_person|
      user = contract_person.person&.user
      next if user.nil? || production.organization.manageable_by?(user)
      next if ProductionPermission.exists?(user: user, production: production)

      OrganizationRole.find_or_create_by!(user: user, organization: production.organization) { |role| role.company_role = "member" }
      ProductionPermission.create!(user: user, production: production, role: "viewer")
      added += 1
    end
    added
  end
end
