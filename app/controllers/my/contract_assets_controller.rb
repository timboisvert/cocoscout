# frozen_string_literal: true

module My
  # The same page as a visual asset request's link, for someone on the
  # contract who has an account (Tim, 2026-11-19: "the account taking over
  # the link"): signed in, with no link to keep, and what they add carries
  # their name.
  #
  # It is the one set of images and details a contracted show has (Tim,
  # 2026-12-06: "One shared set"): the contractor's own production shows
  # these and its Visual Assets opens this page. So it is there whether or
  # not a request is open, until the show's last date: what is missing can
  # be added any time; replacing what is already there follows the
  # request's setting, and with no request only what they added themselves.
  class ContractAssetsController < ApplicationController
    include AssetUploading
    include ContractsHome

    before_action :require_authentication
    before_action :set_contract

    def show
      @assets = asset_assets
      @counts = @assets.counts
    end

    def upload
      perform_asset_upload
    end

    def save_text
      perform_asset_text_save
    end

    private

    def set_contract
      @contract = Contract.visible_to(Current.user).find(params[:id])
      @production = @contract.production
      @request = @production && AssetRequest.current_for(@production)
      @request = nil unless @request&.open?
      last = @production&.shows&.maximum(:date_and_time)
      return if @production && (@request || last.nil? || last >= Time.current.beginning_of_day)

      message = @production ? "#{@production.name} has had its last date, so its images and details are closed." : "This contract has no show to add images and details to."
      if request.format.json? || request.xhr? || !request.get?
        render json: { ok: false, message: message }, status: :gone
      else
        redirect_to contract_home, alert: message
      end
    end

    def asset_production = @production
    def asset_uploader_user = Current.user
    def asset_uploader_name = Current.user.person&.name
    def asset_request_for_log = @request
    def asset_may_replace?(item)
      return @request.allow_replace? || asset_added_through?(item, @request) if @request

      item.record&.uploaded_by_user_id.present? && item.record.uploaded_by_user_id == Current.user.id
    end

    def asset_after_change = @request&.note_activity!

    def asset_page_locals
      { organization: @production.organization, request: @request,
        upload_address: my_contract_assets_upload_path(@contract),
        text_address: ->(spec) { my_contract_assets_text_path(@contract, spec_id: spec.id) },
        can_replace: ->(item) { asset_may_replace?(item) } }
    end
    helper_method :asset_page_locals
  end
end
