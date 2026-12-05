# frozen_string_literal: true

module Manage
  # What contracts pay this organization: for each contract another
  # organization wrote with it, every payment and where it stands, the same
  # lines My Contracts shows (my/contracts/payments). It is what Money
  # opens as on the Producer plan when a contract is connected
  # (Manage::PaidFeatureGate; Tim, 2026-11-30), and a page beside the
  # organization's own money on Pro, so it sits outside the Pro module on
  # purpose. The payee is still the person the contract pays: their bank
  # and W-9 are reached from here, not moved. For owners and managers.
  class ContractIncomeController < Manage::ManageController
    before_action :ensure_org_owner_or_manager

    def index
      @contracts = OpenSections.contracts_with(Current.organization).where.not(status: "draft")
                               .includes(:contractor, :production, :organization, :contract_payments)
                               .order(created_at: :desc).to_a
      return redirect_to(manage_path) if @contracts.empty?

      people_ids = Current.user.people.pluck(:id)
      @payee_contract_ids = @contracts.select { |contract| contract.payee_among?(people_ids) }.map(&:id).to_set
      # Where each contract's payments are sent: this organization's
      # CocoScout balance when the contractor chose it (Pro), or their bank.
      @pay_targets = @contracts.to_h { |contract| [ contract.id, ContractConnections.pay_target(contract) ] }
      payees = @contracts.select { |contract| @payee_contract_ids.include?(contract.id) }
      @needs_bank = payees.any? { |contract| @pay_targets[contract.id].nil? } && Current.user.people.select(&:can_receive_payouts?).empty?
      # Taxes with each organization whose contracts pay them (MyTaxYears).
      @tax_years = MyTaxYears.for(Current.user, organizations: payees.map(&:organization))
      # Inside the full section, or the section's own page until it is started.
      @started = OpenSections.started?(Current.organization, :money)
    end
  end
end
