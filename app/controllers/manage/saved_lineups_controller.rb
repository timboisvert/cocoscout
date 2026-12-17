# frozen_string_literal: true

module Manage
  # The lineups an organization keeps to use again: saved from one
  # production's order, and added to another's.
  class SavedLineupsController < Manage::ManageController
    before_action :set_production
    before_action :check_production_access
    before_action :ensure_user_is_manager

    def create
      lineup = SavedLineup.keep!(@production, params[:name])
      redirect_to manage_casting_order_path(@production), notice: "#{lineup.name} was saved. You can use it on any production cast by #{@production.act_based? ? 'acts' : 'roles'}."
    rescue ActiveRecord::RecordInvalid => e
      redirect_to manage_casting_order_path(@production), alert: "#{e.record.errors.full_messages.to_sentence}."
    end

    def use
      lineup = lineups.find(params[:id])
      added = lineup.add_to!(@production)
      redirect_to manage_casting_order_path(@production),
                  notice: added.zero? ? "Everything in #{lineup.name} is already here." : "#{lineup.name} was added."
    end

    def destroy
      lineup = lineups.find(params[:id]).destroy!
      redirect_to manage_casting_order_path(@production), notice: "#{lineup.name} was deleted. The productions that used it did not change.", status: :see_other
    end

    private

    def lineups = Current.organization.saved_lineups.where(act_based: @production.act_based?)

    def set_production
      return redirect_to(select_organization_path, alert: "Please select an organization first.") unless Current.organization

      @production = Current.organization.productions.find(params[:production_id])
      sync_current_production(@production)
    end
  end
end
