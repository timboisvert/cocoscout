# frozen_string_literal: true

# Everything the contracts page shows about a set of contracts someone is on
# the receiving side of: who is the contractor on each, what there is to
# sign, pay or report, the dates' ticket sales, date requests, connections
# and asset requests. One loader for the two places the same cards appear:
# My Contracts (My::ContractsController) and an organization's Contracts
# section, for the contracts other organizations wrote with it
# (Manage::ContractsWithYouController; Tim, 2026-11-30).
module ContractsPage
  extend ActiveSupport::Concern

  # What a contract is called on these pages: its show, or the organization
  # it is with when it names none.
  def self.title_for(contract)
    contract.production_name.presence || contract.production&.name || "Contract with #{contract.organization.name}"
  end

  private

  def load_contracts_page(scope)
    @contracts = scope.to_a
    # Make sure executed contracts have their signed PDF generated (idempotent).
    @contracts.each(&:ensure_signed_pdf!)
    # The contracts they're the contractor on: the ones with money to receive or pay.
    @people_ids = Current.user.people.pluck(:id)
    @payee_contract_ids = @contracts.select { |contract| contract.payee_among?(@people_ids) }.map(&:id).to_set
    # Whether they still need to connect a bank to be paid: only when a
    # contract has something to pay them (Tim, 2026-11-17: the panel showed
    # on a contract where they pay the organization). The organizations
    # that would pay are named on it.
    # A contract whose payments go into their own organization's balance
    # needs no bank (ContractConnections.pay_target).
    paying = if @payee_contract_ids.any?
      Contract.where(id: @payee_contract_ids.to_a)
              .where(id: ContractPayment.where(direction: "outgoing").where.not(status: %w[cancelled paid]).select(:contract_id))
              .includes(:organization).reject { |contract| ContractConnections.pay_target(contract) }
    else
      []
    end
    @paying_organizations = paying.map { |contract| contract.organization.name }.uniq.sort
    @needs_bank = @paying_organizations.any? && Current.user.people.select(&:can_receive_payouts?).empty?
    # The bank account is connected in the contractor's own organization
    # (Tim, 2026-12-08), when these contracts live in one they run.
    homes = paying.map { |contract| ContractConnections.home_organization(contract) }
    @bank_home = homes.first if @needs_bank && homes.none?(&:nil?) && homes.uniq.one? &&
                                ContractConnections.managed_organization_ids(Current.user).include?(homes.first.id)
    # Taxes with each organization whose contracts pay them (MyTaxYears).
    @tax_years = MyTaxYears.for(Current.user, organizations: @contracts.select { |c| @payee_contract_ids.include?(c.id) }.map(&:organization))
    # Live ticket sales for the contracts' upcoming shows, when the theater
    # sells them on CocoScout and shares the numbers (TicketSalesAccess).
    @ticket_sales = ticket_sales_by_contract
    # What the contractor has asked about each contract's dates, and where
    # each request stands (ContractDateRequests).
    @date_requests = ContractDateRequest.where(contract_id: @payee_contract_ids.to_a).showing_to_asker
                                        .includes(:show, :organization).order(:created_at).group_by(&:contract_id)
    # Each contract's connection to an organization of the contractor's own
    # (ContractConnections): the latest one, and whether one can be requested.
    @connections = ContractConnection.where(contract_id: @contracts.map(&:id)).includes(:linked_organization, :linked_production)
                                     .order(:created_at).index_by(&:contract_id)
    managed = ContractConnections.managed_organization_ids(Current.user)
    # A contract connected to an organization they run shows its ticket
    # numbers there, not here: the card points to it instead.
    @moved_contract_ids = @connections.values.select { |connection| connection.connected? && managed.include?(connection.linked_organization_id) }
                                      .map(&:contract_id).to_set
    @moved_contract_ids.each { |id| @ticket_sales[id] = [] }
    # Images and details the organization is asking for (AssetRequest;
    # Tim, 2026-11-19): the same page as the link, signed in, while open.
    production_ids = @contracts.filter_map(&:production_id)
    @asset_requests = AssetRequest.live.where(production_id: production_ids).includes(:production).order(:created_at)
                                  .index_by(&:production_id).select { |_id, request| request.open? }
    # What needs them now, the same list Home shows (ContractToDos).
    @to_dos = ContractToDos.new(user: Current.user, contracts: @contracts, tax_years: @tax_years)
    # Every payment in the reader's words (ContractorPaymentLines).
    @payment_lines = @contracts.to_h do |contract|
      who = @payee_contract_ids.include?(contract.id) ? "you" : (contract.contractor_name.presence || "the contractor")
      [ contract.id, ContractorPaymentLines.new(contract, who: who) ]
    end
    @connectable_contract_ids = @contracts.select do |contract|
      @payee_contract_ids.include?(contract.id) && contract.status_active? && !@connections[contract.id]&.live? &&
        (managed - [ contract.organization_id ]).any?
    end.map(&:id).to_set
  end

  # { contract_id => [[listing, stats], ...] } for upcoming dates, soonest first.
  def ticket_sales_by_contract
    visible = TicketSalesAccess.listings_for(Current.user).joins(:show).where("shows.date_and_time >= ?", Time.current.beginning_of_day)
                               .includes(:show).order("shows.date_and_time").to_a
    return {} if visible.empty?

    stats = Ticketing::ListingStats.for(visible)
    @contracts.to_h do |contract|
      next [ contract.id, [] ] unless contract.shares_ticket_sales

      show_ids = contract.contract_shows.pluck(:id).to_set
      [ contract.id, visible.select { |l| show_ids.include?(l.show_id) }.first(4).map { |l| [ l, stats[l.id] ] } ]
    end
  end
end
