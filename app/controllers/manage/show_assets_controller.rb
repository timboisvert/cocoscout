# frozen_string_literal: true

module Manage
  # A show's own items from its organization's list of visual assets, on its
  # Settings → Visual Assets (ShowAssets). A picture is checked against the
  # item's specification and kept as it is chosen; a written item is saved
  # by its own box's Save. Nothing here waits for the page's Save Changes.
  class ShowAssetsController < Manage::ManageController
    before_action :set_production
    before_action :check_production_access
    before_action :ensure_user_is_manager
    before_action :set_show
    before_action :set_item

    # POST: one file. Answers JSON (asset_upload_controller.js): ok, or the
    # sentence saying why the file can't be used.
    def upload
      return render(json: { ok: false, message: "#{@spec.name} is a written item." }, status: :unprocessable_content) unless @spec.image?

      check = assets.store_file!(@spec, params[:file], user: Current.user)
      return render(json: { ok: false, message: check.message }, status: :unprocessable_content) unless check.ok?

      render json: { ok: true }
    rescue ActiveRecord::RecordInvalid => e
      render json: { ok: false, message: e.record.errors.full_messages.to_sentence }, status: :unprocessable_content
    end

    # PATCH: a written item's box. Its switch off, the box sends no words:
    # the date goes back to the production's.
    def save_text
      return redirect_to(tab_path, alert: "#{@spec.name} is an image.", status: :see_other) unless @spec.text?
      return redirect_to(tab_path, alert: "This #{event_word} can't have its own #{@item.noun}.", status: :see_other) unless @item.overridable?

      assets.store_text!(@spec, params[:text], user: Current.user)
      if assets.item(@spec).own?
        redirect_to tab_path, notice: "This #{event_word} has its own #{@item.noun}.", status: :see_other
      else
        redirect_to tab_path, notice: back_to_the_production, status: :see_other
      end
    rescue ActiveRecord::RecordInvalid => e
      redirect_to tab_path, alert: e.record.errors.full_messages.to_sentence, status: :see_other
    end

    def remove
      if assets.remove!(@spec)
        redirect_to tab_path, notice: back_to_the_production, status: :see_other
      else
        redirect_to tab_path, alert: "This #{event_word} has no #{@item.noun} of its own.", status: :see_other
      end
    end

    def copy_to_series
      return redirect_to(tab_path, alert: "This #{event_word} has no #{@item.noun} of its own to use.", status: :see_other) unless @item.image? && @item.own?
      return redirect_to(tab_path, alert: "This #{event_word} isn't part of a series.", status: :see_other) if assets.series_dates.empty?

      assets.copy_to_series!(@spec, user: Current.user)
      redirect_to tab_path, notice: "Every date in the series now uses this #{@item.noun}.", status: :see_other
    rescue ActiveRecord::RecordInvalid => e
      redirect_to tab_path, alert: e.record.errors.full_messages.to_sentence, status: :see_other
    end

    private

    def assets
      @assets ||= ShowAssets.new(@show)
    end

    def event_word = @show.event_type.to_s.titleize.downcase.presence || "event"

    # What the date has now that its own is gone: the production's, when the
    # production has one, and otherwise nothing.
    def back_to_the_production
      if @item.inherited.present?
        "This #{event_word} now uses #{helpers.possessive(@production.name)} #{@item.noun}."
      else
        "This #{event_word} no longer has its own #{@item.noun}."
      end
    end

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

    # The item on the organization's list, never another organization's.
    def set_item
      @spec = assets.spec(params[:spec_id])
      return head(:not_found) unless @spec

      @item = assets.item(@spec)
    end
  end
end
