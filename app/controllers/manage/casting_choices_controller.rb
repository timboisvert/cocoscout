# frozen_string_literal: true

module Manage
  # Choosing someone for one spot on a date (casting_board_controller): the
  # list beside the board, one person's card, and the team's note about them.
  class CastingChoicesController < Manage::ManageController
    include TalentPoolAccess
    include CastablePeople

    before_action :set_production
    before_action :check_production_access
    before_action :ensure_user_is_manager
    before_action :set_show
    before_action :set_person, only: %i[person note]

    # only: "people" draws the list alone, for a search or a filter.
    def index
      @role = @show.available_roles.find(params.expect(:role_id))
      @role.association(:production).target = @production
      @replacing = @show.show_person_role_assignments.where(role: @role).find(params[:assignment_id]) if params[:assignment_id].present?
      keep_filters if params[:from].present?
      @choices = CastingChoices.new(**choosing(@role), from: params[:from], does: params[:does], query: params[:q], available: { "1" => true, "0" => false }[params[:available]],
                                                       kept: Current.user.page_choices[kept_key])
      render partial: params[:only] == "people" ? "manage/casting/choices" : "manage/casting/choosing"
    end

    def person
      @role = @show.available_roles.find(params.expect(:role_id))
      @role.association(:production).target = @production
      @assignment = @show.show_person_role_assignments.find_by(role: @role, assignable: @person)
      @choice = CastingChoices.for_person(@person, **choosing(@role))
      @times_as = CastingHistory.times_as(Current.organization, @person, @role.name)
      @history = CastingHistory.detail(Current.organization, @person, misses: sees_misses?)
      @good_for = CastingLabels.new(Current.organization).names_by_person([ @person.id ], CastingLabel::GOOD_FOR)[@person.id] || []
      @application = applications.latest(@person)
      @note = CastingNote.find_by(organization: Current.organization, person: @person)
      render partial: "manage/casting/person_card"
    end

    def note
      @note = CastingNote.write!(Current.organization, @person, params[:body], by: Current.user)
      render partial: "manage/casting/person_note"
    end

    private

    # "Choose from" and "What they do", kept on this person's account for the
    # production, for the next spot they press (CastingChoices kept:).
    def kept_key = "casting_#{@production.id}"

    def keep_filters
      chosen = { "from" => params[:from].to_s, "does" => params[:does].to_s }
      chosen.merge!("show" => @show.id, "available" => params[:available].to_s) if params[:available].present?
      return if Current.user.page_choices[kept_key] == chosen

      Current.user.update_column(:page_choices, Current.user.page_choices.merge(kept_key => chosen))
    end

    def choosing(role)
      { show: @show, role: role, pools: visible_pools.includes(:production).to_a, applications: applications, misses: sees_misses? }
    end

    def applications
      @applications ||= CastingApplications.new(productions: Current.user.accessible_productions.to_a, first: @production)
    end

    # How often someone couldn't make it is for the owner and managers.
    def sees_misses? = Current.user.superadmin? || Current.organization.manageable_by?(Current.user)

    def set_production
      return redirect_to(select_organization_path, alert: "Please select an organization first.") unless Current.organization

      @production = Current.organization.productions.castable.find(params.expect(:production_id))
      sync_current_production(@production)
    end

    def set_show = @show = @production.shows.find(params.expect(:show_id))

    # Someone cast here stays readable after they leave Contacts.
    def set_person
      @person = castable_people(@show).find_by(id: params[:person_id]) || @show.people.find(params[:person_id])
    end
  end
end
