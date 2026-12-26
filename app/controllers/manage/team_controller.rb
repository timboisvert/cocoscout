# frozen_string_literal: true

module Manage
  class TeamController < Manage::ManageController
    before_action :ensure_user_is_global_manager, except: %i[index]

    def index
      # Redirect to organization settings page with team tab
      redirect_to section_manage_organization_path(Current.organization, section: "team")
    end

    def search
      q = params[:q].to_s.strip

      if q.blank? || q.length < 2
        render partial: "manage/team/search_results",
               locals: { people: [], query: q, team_user_ids: [], pending_emails: [] }
        return
      end

      # Search everyone by name or exact email; the organization's own people
      # by any part of their email too (PersonSearch).
      people = PersonSearch.anyone(q, Current.organization).limit(15).to_a

      # Find user IDs already on this org's team (manager or viewer roles only)
      team_user_ids = Current.organization.organization_roles
        .where(company_role: %w[manager viewer])
        .pluck(:user_id)

      # Find emails with pending team invitations (a contract invitation isn't one)
      pending_emails = Current.organization.team_invitations.where(accepted_at: nil, contract_id: nil).pluck(:email).map(&:downcase)

      render partial: "manage/team/search_results",
             locals: { people: people, query: q, team_user_ids: team_user_ids, pending_emails: pending_emails,
                       connected_ids: PersonSearch.connected_ids(Current.organization, people) }
    end

    def invite
      person = params[:team_invitation][:person_id].present? ? Person.find_by(id: params[:team_invitation][:person_id]) : nil # rubocop:disable CocoScout/UnscopedFind -- invite flow: gated by person.user check; adds to org intentionally

      # If the person has a CocoScout user account, add them directly (no pending invitation)
      if person&.user
        user = person.user

        # Add person to org if not already a member
        unless person.organizations.include?(Current.organization)
          person.organizations << Current.organization
        end

        # Send a notification email (create a pre-accepted invitation so the mailer works)
        invitation_subject = params[:team_invitation][:invitation_subject]
        invitation_message = params[:team_invitation][:invitation_message]
        team_invitation = TeamInvitation.create!(
          email: person.email,
          organization: Current.organization,
          person: person,
          invited_by: Current.user.person,
          accepted_at: Time.current,
          **invited_access
        )

        # On the team with what the invitation says: a manager, or the
        # roles ticked for them (never less than they already had).
        organization_role = OrganizationRole.find_by(user: user, organization: Current.organization) ||
                            OrganizationRole.create!(user: user, organization: Current.organization, person: person, company_role: "viewer")
        team_invitation.apply_access_to!(organization_role)
        Manage::TeamMailer.invite(team_invitation, invitation_subject, invitation_message).deliver_later

        expire_team_cache
        redirect_to section_manage_organization_path(Current.organization, section: "team"), notice: "#{person.name} has been added to the team"
        return
      end

      # No CocoScout account — send a pending invitation email
      @team_invitation = TeamInvitation.new(team_invitation_params.merge(invited_access))
      @team_invitation.organization = Current.organization
      @team_invitation.person_id = person&.id
      @team_invitation.invited_by = Current.user.person
      # Someone found on CocoScout is invited at their own address, which the
      # picker doesn't show for people outside the organization.
      @team_invitation.email = person.email if person && @team_invitation.email.blank?

      default_subject = ContentTemplateService.render_subject("team_organization_invitation", {
        organization_name: Current.organization.name
      })
      default_message = ContentTemplateService.render_body("team_organization_invitation", {
        organization_name: Current.organization.name,
        accept_url: "[accept link will be included]"
      })

      invitation_subject = params[:team_invitation][:invitation_subject] || default_subject
      invitation_message = params[:team_invitation][:invitation_message] || default_message

      if @team_invitation.save
        expire_team_cache
        Manage::TeamMailer.invite(@team_invitation, invitation_subject, invitation_message).deliver_later
        redirect_to section_manage_organization_path(Current.organization, section: "team"), notice: "Invitation sent"
      else
        redirect_to section_manage_organization_path(Current.organization, section: "team"),
                    alert: "Could not send invitation. Please check the email address."
      end
    end

    def revoke_invite
      team_invitation = Current.organization.team_invitations.find_by(id: params[:id], accepted_at: nil)
      if team_invitation
        team_invitation.destroy
        expire_team_cache
        redirect_to section_manage_organization_path(Current.organization, section: "team"), notice: "Invitation revoked"
      else
        redirect_to section_manage_organization_path(Current.organization, section: "team"),
                    alert: "Invitation not found or already accepted"
      end
    end

    def remove_member
      user = Current.organization.users.find_by(id: params[:id])
      if user && user != Current.user
        organization_role = OrganizationRole.find_by(user: user, organization: Current.organization)
        if organization_role
          organization_role.destroy
          expire_team_cache
          respond_to do |format|
            format.json { render json: { success: true } }
            format.html do
              redirect_to section_manage_organization_path(Current.organization, section: "team"), notice: "Team member removed"
            end
          end
        else
          respond_to do |format|
            format.json { render json: { success: false }, status: :unprocessable_content }
            format.html do
              redirect_to section_manage_organization_path(Current.organization, section: "team"),
                          alert: "Could not remove Team member"
            end
          end
        end
      else
        respond_to do |format|
          format.json { render json: { success: false }, status: :unprocessable_content }
          format.html do
            redirect_to section_manage_organization_path(Current.organization, section: "team"),
                        alert: "Unable to remove team member"
          end
        end
      end
    end

    def permissions
      @user = Current.organization.users.find(params[:id])

      # Don't let users access their own permissions page
      if @user == Current.user
        redirect_to section_manage_organization_path(Current.organization, section: "team"),
                    alert: "You cannot manage your own permissions."
        return
      end

      @productions = Current.organization.productions.active.order(:name)
      @organization_role = @user.organization_roles.find_by(organization: Current.organization)

      # Render partial for AJAX/modal requests
      if request.xhr? || request.headers["X-Requested-With"] == "XMLHttpRequest"
        render partial: "manage/productions/permissions_content",
               locals: { user: @user, productions: @productions, organization_role: @organization_role }, layout: false
      else
        # Redirect to organization settings with team tab for direct access
        redirect_to section_manage_organization_path(Current.organization, section: "team")
      end
    end

    # Access by section (OrganizationAccess): a manager, or the roles
    # ticked for them, with grants[section] = none|view|manage only when the
    # grid was changed by hand from what those roles give.
    def update_access
      user = Current.organization.users.find(params[:id])
      organization_role = OrganizationRole.find_by(user: user, organization: Current.organization)
      if organization_role.nil? || user == Current.user || user.id == Current.organization.owner_id
        return render json: { success: false }, status: :unprocessable_content
      end

      organization_role.apply_access!(manager: ActiveModel::Type::Boolean.new.cast(params[:manager]) || false,
                                      roles: Array(params[:roles]) & (OrganizationAccess.role_keys_for(Current.organization) | organization_role.access_roles),
                                      grants: params[:grants].respond_to?(:to_unsafe_h) ? params[:grants].to_unsafe_h : nil)
      expire_team_cache
      render json: { success: true, label: organization_role.access_label, labels: organization_role.access_labels }
    end

    private

    def fetch_team_members
      Rails.cache.fetch(team_cache_key, expires_in: 10.minutes) do
        members = Current.organization.users
                         .joins(:organization_roles)
                         .includes(:default_person, :organization_roles)
                         .where(organization_roles: { organization_id: Current.organization.id,
                                                      company_role: %w[manager viewer member] })
                         .distinct
        members.sort_by { |user| user == Current.user ? [ 0, "" ] : [ 1, user.email_address.downcase ] }
      end
    end

    def team_cache_key
      max_role_updated = OrganizationRole.where(organization: Current.organization).maximum(:updated_at)
      max_user_updated = Current.organization.users.maximum(:updated_at)
      [ "team_members_v1", Current.organization.id, Current.user.id, max_role_updated, max_user_updated ]
    end

    def expire_team_cache
      Rails.cache.delete(team_cache_key)
    end

    def team_invitation_params
      params.require(:team_invitation).permit(:email, :person_id)
    end

    # What the invitation sheet's "What will they do?" says: Manager, or the
    # roles ticked (manage/team/_role_choices).
    def invited_access
      access = params[:access]
      return {} unless access.respond_to?(:[])
      return { invitation_role: "manager", access_roles: [] } if access[:manager] == "1"

      { access_roles: OrganizationAccess.normalize_roles(access[:roles]) & OrganizationAccess.role_keys_for(Current.organization) }
    end
  end
end
