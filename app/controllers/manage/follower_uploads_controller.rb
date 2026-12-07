# frozen_string_literal: true

module Manage
  # A list's page → Add people → Upload a spreadsheet (FollowerUpload;
  # newsletters plan, step 8). Three steps on one address: choose the file,
  # match its columns, and check what it would add before anything is
  # added. The paste flow's rules apply: the person adding states that
  # these people asked to hear from the organization, and who added them is
  # kept.
  class FollowerUploadsController < ManageController
    before_action :set_list

    # Step 1 with no file; step 2 with one; step 3 with `check`.
    def new
      return if params[:file].blank?

      blob = FollowerUpload.blob_for(params[:file], @list)
      return redirect_to(manage_mailing_list_upload_path(@list), alert: "That file is no longer here. Upload it again.") unless blob

      @file = params[:file]
      @upload = FollowerUpload.read(blob)
      @columns = params.key?(:email) ? FollowerUpload::Columns.from(params) : @upload.guess
      return if params[:check].blank?

      @entries = FollowerIntake.new(@list).check(@upload.entries(@columns))
      @counts = @entries.group_by(&:status).transform_values(&:size)
    rescue FollowerUpload::Error => e
      return redirect_to(manage_mailing_list_upload_path(@list), alert: e.message) unless @upload

      flash.now[:alert] = e.message
    end

    # The file goes in, and is kept for the next two steps.
    def create
      file = FollowerUpload.keep!(params[:spreadsheet], @list)
      redirect_to manage_mailing_list_upload_path(@list, file: file), status: :see_other
    rescue FollowerUpload::Error => e
      redirect_to manage_mailing_list_upload_path(@list), alert: e.message, status: :see_other
    end

    def add
      blob = FollowerUpload.blob_for(params[:file], @list)
      return redirect_to(manage_mailing_list_upload_path(@list), alert: "That file is no longer here. Upload it again.") unless blob

      columns = FollowerUpload::Columns.from(params)
      back = manage_mailing_list_upload_path(@list, file: params[:file], check: 1, **columns.to_h.compact)
      unless params[:permission] == "1"
        return redirect_to(back, alert: "Confirm these people signed up to hear from you before adding them.", status: :see_other)
      end

      intake = FollowerIntake.new(@list)
      entries = FollowerUpload.read(blob).entries(columns)
      fresh = intake.check(entries).count(&:addable?)
      if fresh > FollowerUpload::BACKGROUND_OVER
        FollowerUploadJob.perform_later(@list.id, blob.id, columns.to_h.stringify_keys, Current.user.id)
        return redirect_to(manage_mailing_list_path(@list), status: :see_other,
                           notice: "Adding #{helpers.pluralize(helpers.number_with_delimiter(fresh), 'person')} to #{@list.name}. You are notified when it is done.")
      end

      added = intake.add!(entries, kind: "upload", added_by_person: Current.user.person)
      blob.purge_later
      notice = added.zero? ? "Nobody new to add: everyone in the file is already on the list, unsubscribed, bounced, or not an email." : "Added #{helpers.pluralize(helpers.number_with_delimiter(added), 'person')} to #{@list.name}."
      redirect_to manage_mailing_list_path(@list), notice: notice, status: :see_other
    rescue FollowerUpload::Error => e
      redirect_to manage_mailing_list_upload_path(@list, file: params[:file]), alert: e.message, status: :see_other
    end

    private

    def set_list
      @list = Current.organization.mailing_lists.find(params[:id])
    end
  end
end
