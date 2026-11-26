# frozen_string_literal: true

module PublicApi
  module V1
    # Followers: people who asked to hear from the organization, on its
    # mailing lists. Never "subscribers" or "fans".
    class FollowersController < BaseController
      def index
        scope = current_organization.followers.includes(:mailing_lists, :follower_sources)
        scope = scope.joins(:mailing_list_memberships).where(mailing_list_memberships: { mailing_list_id: list_id }) if params[:mailing_list_id].present?
        scope = scope.where(status: params[:status]) if params[:status].present?
        scope = scope.where("LOWER(followers.email) = ?", params[:email].to_s.downcase.strip) if params[:email].present?
        scope = scope.where("followers.updated_at > ?", time_param(:updated_since)) if params[:updated_since].present?
        paginate(scope) { |follower| Api::Presenters.follower(follower) }
      end

      def show
        render_one Api::Presenters.follower(current_organization.followers.find(params[:id]))
      end

      private

      def list_id
        current_organization.mailing_lists.find(integer_param(:mailing_list_id)).id
      end
    end
  end
end
