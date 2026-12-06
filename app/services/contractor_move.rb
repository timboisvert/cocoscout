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
#
# An organization is named after the contractor record, except where
# `names` gives one for a contractor id (Tim, 2026-12-05: the three whose
# record is a person's name become "Dan Feltey Productions" and the like,
# while the record Stars & Garters reads stays the person's).
class ContractorMove
  Row = Struct.new(:contract, :contractor_name, :runs, :outcome, :organization_name, :production_name, :dates_ahead, :people, keyword_init: true)
  Result = Struct.new(:rows, :organizations_made, :contracts_connected, :viewers_added, :failures, keyword_init: true)

  def self.plan(names: {}) = new(names: names).plan

  def self.run!(hold_back: [], names: {}) = new(hold_back: hold_back, names: names).run!

  # names: { contractor id => the name for the organization made for them }
  def initialize(hold_back: [], names: {})
    @hold_back = Array(hold_back).map(&:to_i)
    @names = names.to_h { |id, name| [ id.to_i, name.to_s.strip ] }.reject { |_id, name| name.empty? }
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
        name = made_for[user.id] || @names[contract.contractor_id] || contract.contractor&.name.presence || contract.contractor_name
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

      # Connecting adds the contract's people as viewers itself
      # (ContractConnections.connect!), so they are counted across the row.
      viewers_before = ProductionPermission.where(role: "viewer").count
      if row.outcome.in?(%i[makes joins])
        # Counted by what changed: making someone's organization connects
        # their other contracts in the same moment (ContractConnections.offer_all_for).
        before = Organization.count
        connected_before = ContractConnection.connected.count
        ContractLanding.arrive!(row.contract.reload, organization_name: (row.organization_name if row.outcome == :makes))
        result.organizations_made += Organization.count - before
        result.contracts_connected += ContractConnection.connected.count - connected_before
      end
      ContractLanding.add_viewers!(row.contract)
      result.viewers_added += ProductionPermission.where(role: "viewer").count - viewers_before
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
end
