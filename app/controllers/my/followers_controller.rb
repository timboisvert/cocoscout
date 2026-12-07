# frozen_string_literal: true

module My
  # My Followers (Tim, 2026-11-17): the mailing lists an organization shares
  # with the people on a contract (SharedFollowers), for a contract that
  # hasn't moved into an organization of their own. They look and search.
  # Nothing is sent or downloaded from here (SharedFollowers).
  class FollowersController < ApplicationController
    include OrganizationContext

    before_action :require_authentication
    before_action { @show_my_sidebar = true }

    def index
      @lists = SharedFollowers.my_lists(Current.user)
      # The ones that now live in an organization they run: a pointer each.
      @moved = SharedFollowers.moved_lists(Current.user)
      return redirect_to(my_dashboard_path) if @lists.empty? && @moved.empty?
      # Every list is in an organization they run now: its own Followers page.
      if @lists.empty?
        switch_organization!(@moved.first.last.id)
        return redirect_to(manage_newsletter_followers_path)
      end

      @q = params[:q].to_s.strip
      @rows = @lists.to_h { |list| [ list.id, SharedFollowers.rows(list, q: @q) ] }
    end

    # The old spreadsheet address: it no longer answers with one.
    def download
      redirect_to my_followers_path, alert: SharedFollowers::NO_DOWNLOAD
    end
  end
end
