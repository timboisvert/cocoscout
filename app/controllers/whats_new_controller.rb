# frozen_string_literal: true

# What's new (Tim, 2026-12-15): the list, kept for good, and the launch
# pages its items open. Like Notifications it belongs to neither mode: it
# lists what is for performers, or in production mode what is for teams.
class WhatsNewController < ApplicationController
  include OrganizationContext

  skip_before_action :show_my_sidebar
  before_action :set_item, only: %i[open dismiss]

  def index
    @whats_new = whats_new
    @new = @whats_new.items.index_with { |item| @whats_new.unopened?(item) }
    @whats_new.read_all!
    show_mode_sidebar
  end

  # A press on an item's button: counted, then on to where it goes.
  def open
    whats_new.open!(@item)
    to = params[:second] ? @item.second_destination : @item.destination
    redirect_to to.presence || whats_new_path, allow_other_host: true, status: :see_other
  end

  # The X on the card on Home.
  def dismiss
    whats_new.dismiss!(@item)
    redirect_back fallback_location: my_dashboard_path, status: :see_other
  end

  # A launch page. Until an item that opens it is showing, only a superadmin
  # gets in, and everyone else is taken to the list.
  def page
    @page = LaunchPage.find(params[:page])
    raise ActiveRecord::RecordNotFound unless @page
    return redirect_to(whats_new_path) unless @page.open_to?(Current.user)

    @person = Current.user.person
    render @page.template, layout: "launch"
  end

  private

  def whats_new = WhatsNew.new(Current.user, audience: in_production_mode? ? "production_teams" : "performers", marking: !impersonating?)

  # One that was deleted or taken down since (an old notification's, say) goes to the list.
  def set_item
    @item = WhatsNewItem.showing.find_by(id: params[:id])
    redirect_to whats_new_path unless @item
  end

  def show_mode_sidebar
    if in_production_mode?
      set_current_organization
      set_current_production
      @show_manage_sidebar = true if Current.organization
    end
    @show_my_sidebar = true unless @show_manage_sidebar
  end
end
