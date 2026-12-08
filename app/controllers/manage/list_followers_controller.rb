# frozen_string_literal: true

module Manage
  # Adding people to a list (one, or many pasted, optionally checked first) and taking
  # someone off it.
  class ListFollowersController < ManageController
    before_action :set_list

    # What a paste would add, before anything's added: a fragment the Add
    # people window shows (follower-paste#check).
    def check
      entries = FollowerIntake.new(@list).check(FollowerIntake.parse(params[:text]))
      render partial: "manage/list_followers/check", locals: { entries: entries }
    end

    def create
      intake = FollowerIntake.new(@list)
      # Anyone added by hand, one person or a paste: the person adding them
      # states that they requested the emails, and who added them is kept.
      unless params[:permission] == "1"
        words = params[:text].present? ? "these people signed up" : "this person signed up"
        return redirect_to(manage_mailing_list_path(@list, add: 1), alert: "Confirm #{words} to hear from you before adding them.")
      end

      if params[:text].present?
        entries = FollowerIntake.parse(params[:text])
        kind = "paste"
      else
        entries = FollowerIntake.parse("#{params[:name]}, #{params[:email]}")
        kind = "manual"
      end
      added = intake.add!(entries, kind: kind, added_by_person: Current.user.person)
      left = entries.size - added
      notice = if added.zero? then "Nobody new to add#{' (they were already on it, unsubscribed, bounced, or not an email)' if left.positive?}."
      else "Added #{ActionController::Base.helpers.pluralize(added, 'person')} to #{@list.name}."
      end
      redirect_to manage_mailing_list_path(@list), notice: notice
    end

    def destroy
      follower = @list.followers.find(params[:follower_id])
      @list.mailing_list_memberships.where(follower: follower).destroy_all
      redirect_to manage_mailing_list_path(@list), notice: "#{follower.display_name} is off #{@list.name}."
    end

    private

    def set_list
      @list = Current.organization.mailing_lists.find(params[:id])
    end
  end
end
