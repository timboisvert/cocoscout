# frozen_string_literal: true

# Where a contract's card is for the person looking at it: My Contracts, or
# the Contracts section of the organization the contract lives in (Tim,
# 2026-11-30: contract things leave My). The pages a card opens (requesting
# a date change, adding images and details, reporting ticket sales,
# connecting) are the same pages from either place, so each remembers which
# list its visitor came from and goes back there, under that list's side
# list. The session holds it: Manage::ContractsWithYouController writes
# "organization", My Contracts writes "my".
module ContractsHome
  extend ActiveSupport::Concern
  include OrganizationContext

  included do
    helper_method :contracts_home_path, :contracts_home_name, :contract_home, :contract_home_crumbs
    # My's own tracker would put someone working in their organization back
    # in My mode for opening one of these pages from it.
    skip_before_action :track_my_dashboard, raise: false
    before_action :track_contracts_home
    before_action :show_contracts_home_sidebar
  end

  private

  def remember_contracts_home(place)
    session[:contracts_home] = place
  end

  # They came from their organization's Contracts section, still run that
  # organization, and it still has a contract written with it.
  def contracts_home_organization?
    return @contracts_home_organization if defined?(@contracts_home_organization)

    # These controllers name require_authentication again, which moves it
    # after this concern's callbacks: the session is read here first.
    resume_session
    @contracts_home_organization = Current.user.present? && session[:contracts_home] == "organization" &&
                                   !(controller_path == "my/contracts" && action_name == "index") &&
                                   contracts_home_organization.present?
  end

  def contracts_home_organization
    set_current_organization
    organization = Current.organization
    return unless organization && ContractLanding.readable_organization_ids(Current.user).include?(organization.id)

    organization if OpenSections.contracts_with(organization).exists? || ContractLanding.homeless_contract_ids_in(Current.user, organization).any?
  end

  def contracts_home_path
    contracts_home_organization? ? manage_contracts_with_you_path : my_contracts_path
  end

  # The page of the contract someone was working on, in the list they came
  # from: where its sub-pages (a date request, images and details, ticket
  # sales to report) go back to. The list when there is no contract.
  def contract_home(contract = @contract)
    return contracts_home_path unless contract&.persisted?

    contracts_home_organization? ? manage_contract_with_you_path(contract) : my_contract_path(contract)
  end

  # Breadcrumbs for a page under one contract: the list, then the contract.
  def contract_home_crumbs(contract = @contract)
    crumbs = [ [ contracts_home_name, contracts_home_path ] ]
    crumbs << [ ContractsPage.title_for(contract), contract_home(contract) ] if contract&.persisted?
    crumbs
  end

  def contracts_home_name
    contracts_home_organization? ? "Contracts" : "My Contracts"
  end

  def track_contracts_home
    track_my_dashboard unless contracts_home_organization?
  end

  def show_contracts_home_sidebar
    unless contracts_home_organization?
      @show_my_sidebar = Current.user.present?
      return
    end

    set_current_production
    @show_my_sidebar = false
    @show_manage_sidebar = true
  end
end
