# frozen_string_literal: true

module Manage
  # Per-production casting settings, on the shared settings layout: each topic
  # is its own routed section, so only that section's data loads.
  class CastingSettingsController < ManageController
    include CastingHelper

    # The sections drawn here; Who you cast from (CastFromController) and
    # the roles or running order (RolesController) are sections of the same
    # list, drawn in the same frame (CastingHelper#casting_settings_sections).
    #
    #   how         are people cast in it, roles or acts, each date or the
    #               whole run; for a production not set up yet, set-up itself
    #   dates       which dates are cast
    #   attendance  whether attendance is taken
    SECTIONS = %w[how dates attendance].freeze
    DEFAULT_SECTION = "how"
    # Addresses the older tabs had.
    MOVED_SECTIONS = { "general" => "how", "source" => "cast_from" }.freeze

    before_action :set_production
    # Production team viewers look; managers change things (Tim, 2026-10-17).
    before_action :ensure_user_is_manager
    before_action :set_section, only: [ :show ]
    before_action :load_section_data, only: [ :show ]

    def show; end

    def update
      was_act_based = @production.act_based?
      if @production.update(casting_settings_params)
        # Roles → acts reshapes the lineup (Dancer ×5 becomes five Dancer acts,
        # cast kept); acts → roles folds same-named runs back into one role.
        if !was_act_based && @production.act_based?
          CastingModeConverter.to_acts!(@production)
        elsif was_act_based && @production.role_based?
          CastingModeConverter.to_roles!(@production)
        end

        # Acts are cast date by date; a run that starts keeps the cast it has.
        @production.update!(cast_for: "date") if @production.act_based? && @production.cast_for == "run"
        WholeRun.new(@production).adopt! if @production.cast_for_run? && @production.saved_change_to_cast_for?
        redirect_to settings_return_path, notice: "Casting settings updated."
      else
        @section = DEFAULT_SECTION
        load_section_data
        render :show, status: :unprocessable_content
      end
    end

    # The production's answer (Tim, 2026-11-18): "We cast people in this
    # production" or "We don't cast people in this production". The coming
    # dates are brought into line with it (CastingAnswer). return_to: the
    # page the answer was given on, when that isn't Casting Settings (the
    # production's page, its Casting tab).
    def update_answer
      answer = params[:casts_people].to_s
      if answer == "no"
        CastingAnswer.off!(@production)
        notice = "We don't cast people in #{@production.name}. You can change this in Casting Settings."
      elsif answer == "yes"
        CastingAnswer.on!(@production)
        notice = "We cast people in #{@production.name}."
      end
      redirect_to answer_return_path, notice: notice
    end

    # Which dates are cast (the Which dates? card): all performances, only
    # some kinds of events, or only the dates picked.
    def update_dates
      unless @production.casts_people?
        redirect_to manage_casting_settings_path(@production), alert: "We don't cast people in #{@production.name}. Change that first." and return
      end

      CastingAnswer.choose_rule!(@production, matching: params[:matching], event_types: params[:event_types], show_ids: params[:show_ids])
      redirect_to manage_casting_settings_section_path(production_id: @production, section: "dates"), notice: "The dates were updated."
    end

    private

    # Only a path on this site, and only one of the two pages the answer is
    # asked on outside Casting Settings.
    def answer_return_path
      case params[:return_to].to_s
      when "production" then manage_production_path(@production)
      when "production_edit" then edit_manage_production_path(@production, tab: helpers.production_casting_tab(@production))
      else manage_casting_settings_path(@production)
      end
    end

    # The section a card was saved from.
    def settings_return_path
      case params[:return_to].to_s
      when "cast_from" then manage_casting_talent_pool_path(@production)
      when "attendance" then manage_casting_settings_section_path(production_id: @production, section: "attendance")
      else manage_casting_settings_path(@production)
      end
    end

    def set_section
      @section = params[:section].presence || DEFAULT_SECTION
      return if @section.in?(SECTIONS)
      return redirect_to(manage_casting_talent_pool_path(@production)) if @section.in?(%w[talent_pool cast_from]) || MOVED_SECTIONS[@section] == "cast_from"
      return redirect_to(manage_casting_order_path(@production)) if @section == "roles"

      redirect_to manage_casting_settings_path(@production)
    end

    # Each section loads only what it draws.
    def load_section_data
      case @section
      when "dates"
        @dates = CastingAnswer.upcoming(@production).includes(:location, :location_space, linked_show: { production: :organization }).to_a
        @cast_ids = CastingAnswer.cast_show_ids(@production).to_set
      when "how"
        @lineups = Current.organization.saved_lineups.where(act_based: true).order(:name).to_a if @production.casting_not_set_up?
      end
    end

    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end
      @production = Current.organization.productions.find(params[:production_id])
      sync_current_production(@production)
    end

    def casting_settings_params
      permitted = params.require(:production).permit(:casting_source, :casting_mode, :cast_for, :default_signup_based_casting, :default_attendance_enabled, :sync_linked_casting, :order_by_times, :own_call_times)
      # An unknown mode would raise out of the enum; drop it instead.
      if permitted.key?(:casting_mode) && !Production.casting_modes.key?(permitted[:casting_mode].to_s)
        permitted.delete(:casting_mode)
      end
      permitted
    end
  end
end
