# frozen_string_literal: true

module Manage
  # The first visit to an organization that was made for a contractor
  # (ContractLanding): what it is, why it's theirs, and the contract that
  # lives in it. Shown once: opening it is what marks the organization
  # opened. It greets the organization, never the person (Tim, 2026-11-30:
  # many contractors' person records hold a username, not a name).
  class WelcomeController < Manage::ManageController
    def show
      @organization = Current.organization
      return redirect_to(manage_path) unless @organization&.made_for_contractor? && @organization.owned_by?(Current.user)

      @contracts = OpenSections.contracts_with(@organization).includes(:organization, :production).order(:created_at).to_a
      @organization.update_columns(first_opened_at: Time.current) if @organization.first_opened_at.nil?
    end
  end
end
