# frozen_string_literal: true

# What every section of an audition's page needs (1.5.3): the audition, found
# within the organization, and who may look at it and who may change it.
#
# Anyone who can open its production (or, for the organization's own
# audition, its Sign-ups) reads it and votes, and so does anyone who reviews
# it (Settings, Who reviews), who opens nothing else of the production's. Changing it is for those who
# manage the production, or the organization's Sign-ups for its own audition.
module AuditionPage
  extend ActiveSupport::Concern

  included do
    before_action :set_audition
    helper_method :can_change_audition?, :audition_frame_locals
  end

  private

  def set_audition
    return redirect_to(select_organization_path) unless Current.organization

    @audition = Current.organization.audition_cycles.find(params[:id])
    @production = @audition.production
    if @production && Current.user.can_access_production?(@production)
      sync_current_production(@production)
      return
    elsif @production.nil? && (OrganizationAccess.allows?(Current.user, Current.organization, "signups", :view) || Current.user.manager?)
      return
    elsif Current.user.reviews_audition?(@audition)
      # A reviewer with no place on the team: this audition and nothing
      # else of its production's.
      return
    end

    send_home "You do not have permission to open that audition."
  end

  def can_change_audition?
    return @can_change_audition if defined?(@can_change_audition)

    @can_change_audition =
      if role_opens_this_page? && OrganizationAccess.role_level_for_controller(Current.user, Current.organization, controller_path) == "manage"
        true
      elsif @production
        Current.user.manager_for_production?(@production)
      else
        Current.user.manager?
      end
  end

  def ensure_can_change_audition
    return if can_change_audition?

    send_home "You do not have permission to change that audition."
  end

  # The audition page's frame: its sections, and which one this is.
  def audition_frame_locals(current)
    { audition: @audition, current: current }
  end
end
