# frozen_string_literal: true

module Manage
  class VacancyInvitationsController < ManageController
    before_action :set_production
    # Production team viewers look; managers change things (Tim, 2026-10-17).
    before_action :ensure_user_is_manager
    before_action :set_vacancy
    before_action :set_invitation

    def resend
      # For several acts one person gave up, the invitation goes again for
      # every open one this person is invited to, as it first went.
      acts = @invitation.offered_vacancies
      if acts.size > 1
        key = @vacancy.together? ? "vacancy_invitation_together" : "vacancy_invitation_several"
        VacancyInvitationMailer.invitation_email(@invitation, vacancies: acts, template_key: key).deliver_later
      else
        VacancyInvitationMailer.invitation_email(@invitation).deliver_later
      end
      redirect_to manage_casting_vacancy_path(@production, @vacancy),
                  notice: "Invitation resent to #{@invitation.person.name}."
    end

    private

    def set_production
      @production = Current.organization.productions.find(params[:production_id])
    end

    def set_vacancy
      @vacancy = @production.shows.joins(:role_vacancies).find_by!(role_vacancies: { id: params[:id] }).role_vacancies.find(params[:id])
    end

    def set_invitation
      # One person's invitation may sit on another act of the same set
      @invitation = RoleVacancyInvitation.where(role_vacancy_id: [ @vacancy.id, *@vacancy.act_set.map(&:id), *@vacancy.filled_siblings.map(&:id) ]).find(params[:invitation_id])
    end
  end
end
