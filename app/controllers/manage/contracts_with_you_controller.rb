# frozen_string_literal: true

module Manage
  # Contracts with you: the contracts other organizations have written with
  # this one, in its own Contracts section (Tim, 2026-11-30: a Producer
  # organization's sections show "the tickets, contracts, etc. that other
  # people have with you"; Pro shows those plus the ones it started). The
  # same cards as My Contracts (ContractsPage): read, sign, request dates,
  # add what the other organization requires, and the thread. It is what
  # Contracts opens as on the Producer plan when a contract is connected
  # (Manage::PaidFeatureGate), so it sits outside the Pro module on
  # purpose. For owners and managers, and for a person on one of those
  # contracts, who reads the ones they are on (Tim, 2026-12-04: a viewer
  # reads the contract).
  class ContractsWithYouController < Manage::ManageController
    include ContractsPage

    def index
      @manager = Current.user&.superadmin? || Current.organization&.manageable_by?(Current.user)
      scope = OpenSections.contracts_with(Current.organization)
      scope = scope.where(id: Contract.visible_to(Current.user).select(:id)) unless @manager
      return redirect_to(manage_path, notice: "That part of CocoScout is for your organization's managers.") unless @manager || scope.exists?

      scope = scope.where("contracts.status != 'draft' OR contracts.signing_state = 'out_for_signature'")
                   .includes(:contractor, :production, :organization, :contract_payments,
                             { contract_documents: { file_attachment: :blob } },
                             space_rentals: [ :location, :location_space ])
                   .order(created_at: :desc)
      return redirect_to(manage_path) unless scope.exists?

      # The pages a card opens come back here (ContractsHome).
      session[:contracts_home] = "organization"
      load_contracts_page(scope)
      # Here the contract is where it lives: its ticket numbers show on its
      # card, not a pointer to somewhere else.
      @moved_contract_ids = Set.new
      @ticket_sales = ticket_sales_by_contract
      # Inside the full section, or the section's own page until it is started.
      @started = OpenSections.started?(Current.organization, :contracts)
    end
  end
end
