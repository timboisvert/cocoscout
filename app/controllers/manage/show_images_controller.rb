# frozen_string_literal: true

module Manage
  # A show's own poster and wide image, on its Settings → Visual Assets
  # (ShowImages). Each is checked against the organization's specification
  # and kept as it is chosen; nothing here waits for Save Changes.
  class ShowImagesController < Manage::ManageController
    before_action :set_production
    before_action :check_production_access
    before_action :ensure_user_is_manager
    before_action :set_show
    before_action :set_kind

    # POST: one file. Answers JSON (asset_upload_controller.js): ok, or the
    # sentence saying why the file can't be used.
    def upload
      check = images.store!(@kind, params[:file])
      return render(json: { ok: false, message: check.message }, status: :unprocessable_content) unless check.ok?

      render json: { ok: true }
    rescue ActiveRecord::RecordInvalid => e
      render json: { ok: false, message: e.record.errors.full_messages.to_sentence }, status: :unprocessable_content
    end

    def remove
      noun = images.image(@kind).noun
      if images.remove!(@kind)
        redirect_to tab_path, notice: "This #{event_word} now uses #{helpers.possessive(@production.name)} #{noun}.", status: :see_other
      else
        redirect_to tab_path, alert: "This #{event_word} has no #{noun} of its own.", status: :see_other
      end
    end

    def copy_to_series
      image = images.image(@kind)
      return redirect_to(tab_path, alert: "This #{event_word} has no #{image.noun} of its own to use.", status: :see_other) unless image.own?
      return redirect_to(tab_path, alert: "This #{event_word} isn't part of a series.", status: :see_other) if images.series_dates.empty?

      images.copy_to_series!(@kind)
      redirect_to tab_path, notice: "Every date in the series now uses this #{image.noun}.", status: :see_other
    rescue ActiveRecord::RecordInvalid => e
      redirect_to tab_path, alert: e.record.errors.full_messages.to_sentence, status: :see_other
    end

    private

    def images
      @images ||= ShowImages.new(@show)
    end

    def event_word = @show.event_type.to_s.titleize.downcase.presence || "event"

    def tab_path = manage_edit_show_path(@production, @show, tab: ProductionsHelper::SHOW_VISUAL_ASSETS_TAB)

    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end
      @production = Current.organization.productions.find(params[:production_id])
      sync_current_production(@production)
    end

    def set_show
      @show = @production.shows.find(params[:id])
    end

    def set_kind
      @kind = params[:kind].to_s
      head :not_found unless ShowImages::KINDS.key?(@kind)
    end
  end
end
