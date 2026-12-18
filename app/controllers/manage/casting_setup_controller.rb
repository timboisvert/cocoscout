# frozen_string_literal: true

module Manage
  # Set up casting for a production, on one page (Tim, 2026-12-16): how
  # you cast it, or that you don't cast people in it. The choice is saved at
  # once, and who you cast from comes next, on the production's talent
  # pools page. Roles and acts are added in place on their own page, and
  # which dates are cast is in Casting Settings. It starts from the Next
  # steps list on the production's page or the "Not set up" panel on its
  # casting board.
  class CastingSetupController < Manage::ManageController
    # How a production is cast, as the page words it, and what each means
    # underneath.
    WAYS = {
      "lineup" => { casting_mode: "act_based", cast_for: "date" },
      "roles" => { casting_mode: "role_based", cast_for: "date" },
      "run" => { casting_mode: "role_based", cast_for: "run" }
    }.freeze

    before_action :set_production
    before_action :check_production_access
    before_action :ensure_user_is_manager
    before_action :ensure_setup_applies

    # Set-up is the first state of Casting Settings' How you cast.
    def how
      flash.keep
      redirect_to manage_casting_settings_path(@production)
    end

    def save_how
      if params[:way] == "none"
        Production.transaction do
          CastingAnswer.off!(@production)
          @production.update!(casting_setup_completed: true)
        end
        return redirect_to(manage_production_path(@production), notice: "We don’t cast people in #{@production.name}. You can change that in Casting Settings.")
      end

      way = WAYS[params[:way].to_s]
      return redirect_to(manage_casting_setup_path(@production), alert: "Choose how you cast it.") unless way

      Production.transaction do
        @production.update!(casting_source: "talent_pool", casting_setup_completed: true, **way)
        CastingAnswer.choose_rule!(@production, matching: @production.casting_event_matching)
        WholeRun.new(@production).adopt! if @production.cast_for_run?
        if @production.act_based? && params[:lineup_id].present?
          Current.organization.saved_lineups.where(act_based: true).find_by(id: params[:lineup_id])&.add_to!(@production)
        end
      end
      redirect_to manage_casting_talent_pool_path(@production), notice: "Casting is set up for #{@production.name}. Next, choose who you cast from."
    end

    private

    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end
      @production = Current.organization.productions.find(params.require(:production_id))
      sync_current_production(@production)
    end

    # Set-up is for a production people are cast in that isn't set up yet.
    # Anything else has a truer place to go.
    def ensure_setup_applies
      if !@production.castable?
        redirect_to manage_production_path(@production), alert: "Casting isn't available for this production."
      elsif @production.casting_state == :off
        redirect_to manage_casting_settings_path(@production),
                    notice: "We don't cast people in #{@production.name}. Change that here, and then you can set up casting."
      elsif @production.casting_state == :on
        redirect_to manage_casting_settings_path(@production),
                    notice: "Casting is already set up for #{@production.name}. You can change it here."
      end
    end
  end
end
