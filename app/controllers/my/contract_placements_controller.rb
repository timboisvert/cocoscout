# frozen_string_literal: true

module My
  # One button for someone who runs an organization and has contracts from
  # another organization that live nowhere yet: every such contract, where
  # each would go, and "Put them in <their organization>"
  # (ContractLanding.unplaced_contracts_for, .placement). The list and the
  # button are at the top of their organization's Contracts page, in
  # production mode (manage/contracts_with_you/_to_place), which is where
  # their sign-in lands, once, in place of the four connect steps once per
  # contract (the audit, 2026-12-04: DK was walked through them twice, back
  # to back). A contract whose dates have to be lined up against dates the
  # production already has goes through those steps, from its row.
  class ContractPlacementsController < ApplicationController
    include ContractsHome

    before_action :require_authentication
    before_action :set_contracts

    # Any link here opens the organization's Contracts, where the list is.
    def show
      switch_organization!(@organization.id)
      redirect_to manage_contracts_with_you_path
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
      switch_organization!(@organization.id) if placed.empty?
      return redirect_to(manage_contracts_with_you_path, alert: "Those contracts can't be connected right now.") if placed.empty?

      switch_organization!(@organization.id)
      senders = placed.map { |connection| connection.organization.name }.uniq.to_sentence
      redirect_to manage_contracts_with_you_path,
                  notice: "Your #{'contract'.pluralize(placed.size)} with #{senders} #{placed.one? ? 'is' : 'are'} now connected to your organization, #{@organization.name}."
    end

    # "Not now": each offer is put away, and stays as a quiet link on its
    # contract's card.
    def not_now
      @contracts.each { |contract| ContractConnections.not_now!(contract, user: Current.user) }
      redirect_to manage_contracts_with_you_path
    end

    private

    def set_contracts
      @contracts = ContractLanding.unplaced_contracts_for(Current.user)
      return redirect_to(contracts_home_path) if @contracts.empty?

      @organizations = Organization.where(id: ContractConnections.managed_organization_ids(Current.user))
                                   .where.not(id: @contracts.map(&:organization_id)).order(:name).to_a
      return redirect_to(contracts_home_path) if @organizations.empty?

      home = ContractLanding.homes_for(Current.user)[@contracts.first.id]
      @organization = @organizations.find { |organization| organization.id == params[:organization_id].to_i } ||
                      @organizations.find { |organization| organization.id == home } || @organizations.first
    end
  end
end
