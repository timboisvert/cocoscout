# frozen_string_literal: true

module My
  # One page, one button, for someone who runs an organization and has
  # contracts from another organization that live nowhere yet: every such
  # contract, where each would go, and "Put them in <their organization>"
  # (ContractLanding.unplaced_contracts_for, .placement). It is where their
  # sign-in lands, once, in place of the four connect steps once per
  # contract (the audit, 2026-12-04: DK was walked through them twice, back
  # to back). A contract whose dates have to be lined up against shows the
  # production already has goes through those steps, from its row.
  class ContractPlacementsController < ApplicationController
    include ContractsHome

    before_action :require_authentication
    before_action :set_contracts

    def show
      @placements = @contracts.map { |contract| ContractLanding.placement(contract, @organization) }
    end

    # Puts every contract with nothing to choose where the page said.
    def create
      placed = []
      @contracts.each do |contract|
        placement = ContractLanding.placement(contract, @organization)
        next if placement.needs_choosing
        next unless ContractConnections.organizations_for(Current.user, contract).exists?(id: @organization.id)

        placed << ContractConnections.request!(contract: contract, user: Current.user, organization: @organization,
                                               production: placement.production, new_production_name: placement.new_name)
      rescue ActiveRecord::RecordInvalid, ContractConnections::NotAllowed
        next
      end
      return redirect_to(my_place_contracts_path(organization_id: @organization.id), alert: "Those contracts can't be placed right now.") if placed.empty?

      switch_organization!(@organization.id)
      senders = placed.map { |connection| connection.organization.name }.uniq.to_sentence
      redirect_to manage_contracts_with_you_path,
                  notice: "Your #{'contract'.pluralize(placed.size)} with #{senders} #{placed.one? ? 'is' : 'are'} now in #{@organization.name}."
    end

    # "Not now": each offer is put away, and stays as a quiet link on its
    # contract's card.
    def not_now
      @contracts.each { |contract| ContractConnections.not_now!(contract, user: Current.user) }
      redirect_to contracts_home_path
    end

    private

    def set_contracts
      @contracts = ContractLanding.unplaced_contracts_for(Current.user)
      return redirect_to(contracts_home_path) if @contracts.empty?

      @organizations = Organization.where(id: ContractConnections.managed_organization_ids(Current.user))
                                   .where.not(id: @contracts.map(&:organization_id)).order(:name).to_a
      return redirect_to(contracts_home_path) if @organizations.empty?

      @organization = @organizations.find { |organization| organization.id == params[:organization_id].to_i } || @organizations.first
    end
  end
end
