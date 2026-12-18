# frozen_string_literal: true

module Manage
  # One date's casting settings, on the settings frame its production's
  # use: whether the date is cast, and what it does its own way (who it is
  # cast from, roles or acts). Each of those uses the production's until
  # the date overrides it, the way a date's ticket settings do (Tim,
  # 2026-12-18). It replaced the window on the cast board. The date's own
  # roles or running order is the other section (DateOrdersController).
  class DateCastingSettingsController < Manage::ManageController
    before_action :set_production
    before_action :check_production_access
    before_action :ensure_user_is_manager
    before_action :set_show

    def show; end

    # One card at a time: each sends only its own fields.
    def update
      given = params.fetch(:show, {}).permit(:casting_enabled, :own_casting_source, :casting_source, :own_casting_mode, :casting_mode, :sync_linked_casting,
                                                  :own_order_times, :order_by_times, :own_call_setting, :own_call_times)
      attrs = {}
      attrs[:casting_enabled] = given[:casting_enabled] == "1" if given.key?(:casting_enabled)
      if given.key?(:own_casting_source)
        own = given[:own_casting_source] == "1" && Show.casting_sources.key?(given[:casting_source].to_s)
        attrs[:casting_source] = own ? given[:casting_source] : nil
      end
      if given.key?(:own_casting_mode)
        own = given[:own_casting_mode] == "1" && Production.casting_modes.key?(given[:casting_mode].to_s)
        attrs[:casting_mode] = own ? given[:casting_mode] : nil
      end

      # In order or by times, and whose call time: this date's own answer, or
      # nil for the production's.
      attrs[:order_by_times] = (given[:own_order_times] == "1" ? given[:order_by_times] == "1" : nil) if given.key?(:own_order_times)
      attrs[:own_call_times] = (given[:own_call_setting] == "1" ? given[:own_call_times] == "1" : nil) if given.key?(:own_call_setting)

      # This date's own answer about keeping one cast with its linked dates
      attrs[:sync_linked_casting] = given[:sync_linked_casting] == "1" if given.key?(:sync_linked_casting)
      joins = attrs[:sync_linked_casting] && !@show.syncs_linked_casting?

      was_act_based = @show.act_based?
      if @show.update(attrs)
        # Joining again is the one moment the linked dates take this date's
        # roles and cast.
        LinkedCastSync.new(@show).push! if joins
        # Roles to acts makes a role of several people one act per person;
        # acts to roles folds same-named runs into one role. The cast is kept.
        if !was_act_based && @show.act_based?
          CastingModeConverter.to_acts_for_show!(@show)
        elsif was_act_based && @show.role_based?
          CastingModeConverter.to_roles_for_show!(@show)
        end
        back = params[:return_to] == "cast" ? manage_casting_show_cast_path(@production, @show) : manage_casting_show_settings_path(@production, @show)
        redirect_to back, notice: "The settings for this date were updated.", status: :see_other
      else
        redirect_to manage_casting_show_settings_path(@production, @show), alert: @show.errors.full_messages.to_sentence, status: :see_other
      end
    end

    private

    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end
      @production = Current.organization.productions.find(params.expect(:production_id))
      sync_current_production(@production)
    end

    def set_show
      @show = @production.shows.find(params.expect(:show_id)) unless performed?
    end
  end
end
