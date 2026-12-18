# frozen_string_literal: true

module Manage
  # Lineups, from Casting's front page: the running orders and lists of
  # roles the organization keeps to use again. One is saved from a
  # production's running order or roles, and used from there too.
  class LineupsController < Manage::ManageController
    before_action :require_organization
    before_action :ensure_user_is_global_manager, only: :destroy

    def index
      @lineups = Current.organization.saved_lineups.by_name.to_a
    end

    def destroy
      lineup = Current.organization.saved_lineups.find(params.expect(:id)).destroy!
      redirect_to manage_casting_lineups_path, notice: "#{lineup.name} was deleted. The productions that used it did not change.", status: :see_other
    end

    private

    def require_organization
      redirect_to select_organization_path, alert: "Please select an organization first." unless Current.organization
    end
  end
end
