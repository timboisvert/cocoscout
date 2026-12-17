# frozen_string_literal: true

module Manage
  # A new production is a name and who puts it on (Tim, 2026-12-16). Dates,
  # casting, tickets, and pay come next, in any order, from the Next steps
  # list on the production's page (ProductionNextSteps).
  class ProductionWizardController < Manage::ManageController
    before_action :ensure_user_is_global_manager
    # A Producer-plan organization at its limit gets the upgrade pitch
    # before the window, not after it.
    before_action :enforce_free_production_limit, only: %i[name create_production]

    # Every "Add a production" link lands here: the window opens on the
    # productions list.
    def name
      redirect_to manage_productions_path(new: 1, next: params[:next].presence_in(%w[show_wizard]))
    end

    def create_production
      name = params[:name].to_s.squish
      return redirect_to(manage_productions_path(new: 1), alert: "Enter a name for the production.") if name.blank?

      # Someone else's production comes with a contract, which makes it.
      if params[:who] == "visiting" && Current.organization.feature_available?(:contracts)
        return redirect_to(manage_new_contract_wizard_path(production_name: name))
      end

      production = Current.organization.productions.new(name: name, next_steps: true)
      return redirect_to(manage_productions_path(new: 1), alert: production.errors.full_messages.to_sentence) unless production.save

      session[:current_production_id_for_organization] ||= {}
      session[:current_production_id_for_organization]["#{Current.user&.id}_#{Current.organization&.id}"] = production.id

      if params[:next] == "show_wizard"
        redirect_to manage_shows_wizard_path(production)
      else
        redirect_to manage_production_path(production)
      end
    end

    # "Not needed" on a next step. Pay is the one step with no other place
    # that says so.
    def skip_step
      production = Current.organization.productions.find(params[:production_id])
      production.update!(pays_performers: false) if params[:step] == "pay"
      redirect_to manage_production_path(production)
    end
  end
end
