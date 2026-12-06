# frozen_string_literal: true

module PublicApi
  module V1
    # Followers: people who asked to hear from the organization, on its
    # mailing lists. Never "subscribers" or "fans". People who follow only
    # through another organization's ticket sales are for use on CocoScout
    # and aren't here (Follower.downloadable).
    class FollowersController < BaseController
      def index
        scope = current_organization.followers.downloadable.includes(:mailing_lists, :follower_sources)
        scope = scope.joins(:mailing_list_memberships).where(mailing_list_memberships: { mailing_list_id: list_id }) if params[:mailing_list_id].present?
        scope = scope.where(status: params[:status]) if params[:status].present?
        scope = scope.where("LOWER(followers.email) = ?", params[:email].to_s.downcase.strip) if params[:email].present?
        scope = scope.where("followers.updated_at > ?", time_param(:updated_since)) if params[:updated_since].present?
        paginate(scope) { |follower| Api::Presenters.follower(follower) }
      end

      def show
        render_one Api::Presenters.follower(current_organization.followers.downloadable.find(params[:id]))
      end

      # POST /v1/followers { email, name, mailing_list_ids }
      # Adds to the main list when no lists are named. Someone who
      # unsubscribed is never added back, and a bounced address never gets
      # email.
      def create
        email = body.require(:email).to_s.strip
        lists = body[:mailing_list_ids].present? ? current_organization.mailing_lists.where(archived_at: nil).find(Array(body[:mailing_list_ids])) : [ MailingList.main_for!(current_organization) ]
        results = lists.map do |list|
          entry = FollowerIntake::Entry.new(name: body[:name].to_s.squish.presence, email: email, status: nil)
          intake = FollowerIntake.new(list)
          status = intake.check([ entry ]).first.status
          intake.add!([ entry ], kind: "api") if status == "new"
          { mailing_list_id: list.id, result: status == "new" ? "added" : status }
        end
        follower = current_organization.followers.downloadable.find_by("LOWER(email) = ?", email.downcase)
        added = results.any? { |r| r[:result] == "added" }
        render_one({ follower: follower && Api::Presenters.follower(follower.reload), lists: results }, status: added ? :created : :ok)
      end

      # POST /v1/followers/:id/unsubscribe: honor an unsubscribe from another tool.
      def unsubscribe
        follower = current_organization.followers.downloadable.find(params[:id])
        follower.unsubscribe!
        render_one Api::Presenters.follower(follower.reload)
      end

      private

      def list_id
        current_organization.mailing_lists.find(integer_param(:mailing_list_id)).id
      end
    end
  end
end
