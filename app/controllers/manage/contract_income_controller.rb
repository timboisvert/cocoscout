# frozen_string_literal: true

module Manage
  # What contracts pay this organization: for each contract another
  # organization wrote with it, every payment and where it stands, the same
  # lines My Contracts shows (my/contracts/payments). It is what Money
  # opens as on the Producer plan when a contract is connected
  # (Manage::PaidFeatureGate; Tim, 2026-11-30), and a page beside the
  # organization's own money on Pro, so it sits outside the Pro module on
  # purpose. It is also where the organization is paid (Tim, 2026-12-08:
  # contract pay is set up in the contractor's organization, never on My
  # Payments): into its CocoScout balance on Pro, and otherwise into the
  # bank account the contractor already has for their own pay, which is
  # connected from here when there is none. For owners and managers.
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
      # CocoScout balance when it has one (Pro), or the contractor's bank
      # account (ContractConnections.pay_target). Nobody chooses.
      @pay_targets = @contracts.to_h { |contract| [ contract.id, ContractConnections.pay_target(contract) ] }
      payees = @contracts.select { |contract| @payee_contract_ids.include?(contract.id) }
      # The balance, while contract money goes into it.
      @balance_cents = CocoScoutBalance.available_cents(Current.organization) if @pay_targets.values.any? { |target| target&.id == Current.organization.id }
      # The bank account their contracts are deposited in, when no balance
      # takes them: the one they already have, or none yet.
      to_bank = payees.select { |contract| @pay_targets[contract.id].nil? }
      # The person those contracts pay: the bank account is that person's own.
      @bank_person = (to_bank.filter_map { |contract| contract.contractor&.person }.uniq + Current.user.people.to_a).find(&:can_receive_payouts?) if to_bank.any?
      @needs_bank = to_bank.any? && @bank_person.nil?
      # Taxes with each organization whose contracts pay them (MyTaxYears).
      @tax_years = MyTaxYears.for(Current.user, organizations: payees.map(&:organization))
      # Inside the full section, or the section's own page until it is started.
      @started = OpenSections.started?(Current.organization, :money)
    end
  end
end
