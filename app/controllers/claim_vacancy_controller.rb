# frozen_string_literal: true

class ClaimVacancyController < ApplicationController
  allow_unauthenticated_access
  before_action :set_invitation

  def show
    return if open_another_act

    @vacancy = @invitation.role_vacancy
    @role = @vacancy.role
    @show = @vacancy.show
    @production = @show.production
    set_acts

    # Get other cast members for display (excluding the person who vacated)
    @other_cast_assignments = @show.show_person_role_assignments
                                   .includes(:role)
                                   .where.not(
                                     assignable_type: @vacancy.vacated_by_type,
                                     assignable_id: @vacancy.vacated_by_id
                                   )
                                   .order("roles.position ASC")
  end

  def claim
    return if open_another_act

    if @invitation.expired?
      redirect_to claim_vacancy_path(@invitation.token), alert: "This invitation has expired or the vacancy has been filled."
      return
    end

    if @invitation.claimed?
      redirect_to claim_vacancy_path(@invitation.token), alert: "You've already claimed this role."
      return
    end

    # Several acts one person gave up (Tim, 2026-12-12): all of them when
    # they go to one person, or the ones ticked when different people may
    # take different acts.
    @vacancy = @invitation.role_vacancy
    set_acts
    if @several
      chosen = if @together
        @acts
      else
        ids = Array(params[:vacancy_ids]).map(&:to_i)
        @acts.select { |act| ids.include?(act.id) }
      end

      if chosen.empty?
        redirect_to claim_vacancy_path(@invitation.token), alert: "Please choose at least one #{@unit}."
      elsif RoleVacancy.claim_several!(@invitation.person, chosen)
        redirect_to claim_vacancy_success_path(@invitation.token, vacancy_ids: chosen.map(&:id).join(","))
      else
        redirect_to claim_vacancy_path(@invitation.token), alert: "Someone else claimed one of them first. Here's what's still open."
      end
      return
    end

    if @invitation.claim!
      # The claim! method handles updating the vacancy status and creating the cast assignment
      redirect_to claim_vacancy_success_path(@invitation.token)
    else
      redirect_to claim_vacancy_path(@invitation.token), alert: "Something went wrong. Please try again."
    end
  end

  def success
    @vacancy = @invitation.role_vacancy
    @role = @vacancy.role
    @show = @vacancy.show
    @production = @show.production

    # The acts just claimed, when there were several: only ones this person
    # now holds are listed.
    ids = params[:vacancy_ids].to_s.split(",").map(&:to_i).reject(&:zero?)
    @claimed = ids.any? ? RoleVacancy.in_lineup_order(@show, RoleVacancy.filled.where(id: ids, show: @show, filled_by: @invitation.person).includes(:role).to_a) : []
    @lineup_numbers = @show.act_based? ? Role.lineup_numbers_for(@show.available_roles.to_a) : {}
  end

  def decline
    if @invitation.expired?
      redirect_to my_dashboard_path, alert: "This invitation has expired or the vacancy has been filled."
      return
    end

    if @invitation.decline_all!
      redirect_to my_dashboard_path, notice: "You've declined the invitation."
    else
      redirect_to my_dashboard_path, alert: "Something went wrong. Please try again."
    end
  end

  private

  # What this invitation offers: one act, or several acts one person gave up
  # (RoleVacancyInvitation#offered_vacancies), and whether they go to one
  # person.
  def set_acts
    show = @vacancy.show
    @acts = @invitation.offered_vacancies
    @several = @acts.size > 1
    @together = @several && @vacancy.together?
    @unit = RoleVacancy.unit_for(show, @acts)
    @lineup_numbers = show.act_based? ? Role.lineup_numbers_for(show.available_roles.to_a) : {}
  end

  # The act this link was for has been taken or closed, but the same person
  # is still invited to another of the acts given up with it: the link opens
  # that one instead of saying nothing is left.
  def open_another_act
    return false if @invitation.claimed? || @invitation.can_claim?

    other = @invitation.claimable_sibling
    return false unless other

    redirect_to claim_vacancy_path(other.token)
    true
  end

  def set_invitation
    @invitation = RoleVacancyInvitation.find_by!(token: params[:token])
  rescue ActiveRecord::RecordNotFound
    redirect_to root_path, alert: "Invalid or expired invitation link."
  end
end
