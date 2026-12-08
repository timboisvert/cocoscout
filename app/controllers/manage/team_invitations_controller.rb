# frozen_string_literal: true

module Manage
  class TeamInvitationsController < Manage::ManageController
    include InvitationSignIn

    allow_unauthenticated_access only: %i[accept do_accept]

    skip_before_action :require_current_organization, only: %i[accept do_accept]
    skip_before_action :show_manage_sidebar

    before_action :set_team_invitation, only: %i[accept do_accept]
    before_action :ensure_user_is_manager, except: %i[accept do_accept]

    def accept
      # Load all profiles with this email for selection
      @available_profiles = Person.where(email: @team_invitation.email.downcase)
      @existing_user = User.find_by(email_address: @team_invitation.email.downcase)
    end

    def do_accept
      # Try and find the user accepting the invitation
      user = User.find_by(email_address: @team_invitation.email.downcase)

      # Set up instance variables for the view (in case we need to re-render)
      @available_profiles = Person.where(email: @team_invitation.email.downcase)
      @existing_user = user

      # Use the person_id stored on the invitation (selected when inviting)
      # Fall back to first profile with this email if no person_id was set
      if @team_invitation.person_id.present?
        person = Person.find_by(id: @team_invitation.person_id)
      else
        person = @available_profiles.first
      end

      new_account = user.nil?
      if user
        if proved_invited_account?(user)
          # The right password, or already signed in to this account (for
          # example after signing in with a code and coming back).
        else
          @authentication_error = true
          @user = user
          render :accept, status: :unprocessable_content and return
        end
      else
        user = User.new(email_address: @team_invitation.email.downcase)
        user.password = params[:password]
        # The invitation link came to this address, so opening it proves it.
        user.email_verified_at = Time.current
        # Their profile is linked below (person.user = user), once the user exists.

        unless user.valid?
          @user = user
          render :accept, status: :unprocessable_content and return
        end

        user.save!
      end

      # Now link the person and user if they aren't already linked. Create the
      # person if it doesn't exist
      if person
        person.user = user
        person.save!
      else
        person = Person.new(email: @team_invitation.email.downcase, name: @team_invitation.email.split("@").first,
                            user: user)
        person.save!
        AuthMailer.signup(person.user).deliver_later
      end
      user.update!(default_person: person) if user.default_person.nil?

      # Onto a contract (a contract person, docs/contract_people_plan.md):
      # they live on My. No role in the organization, no production
      # permission, not one of the organization's people.
      if @team_invitation.contract_invite?
        contract = @team_invitation.contract
        ContractPerson.find_or_create_by!(contract: contract, person: person)
        @team_invitation.update(accepted_at: Time.current)
        start_invited_session(user, new_account: new_account)
        return redirect_to my_contracts_path, status: :see_other,
                           notice: "You're on #{contract.contractor_name}'s contract with #{contract.organization.name}."
      end

      # Add the person to the organization if not already added
      unless person.organizations.include?(@team_invitation.organization)
        person.organizations << @team_invitation.organization
      end

      # Set a role and the organization (viewer by default, notifications off)
      # Store the person_id so we know which profile was invited for this team role
      existing_role = OrganizationRole.find_by(user: user, organization: @team_invitation.organization)
      if existing_role
        # Upgrade "member" to "viewer" if this is an org team invitation (not production-specific)
        # "member" is a minimal role for production-only access, org invites should be "viewer" or higher
        updates = {}
        if existing_role.company_role == "member" && !@team_invitation.production_invite?
          updates[:company_role] = "viewer"
        end
        if @team_invitation.person_id.present? && existing_role.person_id != @team_invitation.person_id
          updates[:person_id] = @team_invitation.person_id
        end
        existing_role.update!(updates) if updates.any?
      else
        # An organization invite makes a viewer; a production invite makes a
        # member, whose access is the production permission below.
        existing_role = OrganizationRole.create!(
          user: user,
          organization: @team_invitation.organization,
          company_role: @team_invitation.production_invite? ? "member" : "viewer",
          person_id: person&.id
        )
      end
      # An invitation to the organization's own team carries what they'll do
      # there: a manager, or their roles (TeamInvitation#apply_access_to!).
      @team_invitation.apply_access_to!(existing_role) unless @team_invitation.production_invite?

      # If this is a production-specific invitation, create the production permission
      if @team_invitation.production_invite?
        ProductionPermission.find_or_create_by!(user: user, production: @team_invitation.production) do |perm|
          perm.role = @team_invitation.invitation_role || "viewer"
        end

        # Enable notifications for the new team member on this production
        ProductionNotificationSetting.find_or_create_by!(user: user, production: @team_invitation.production) do |s|
          s.enabled = true
        end
      end

      # Mark the invitation as accepted
      @team_invitation.update(accepted_at: Time.current)

      # Sign the user in
      start_invited_session(user, new_account: new_account)

      # Set the current organization in session
      user_id = user&.id
      if user_id
        session[:current_organization_id] ||= {}
        session[:current_organization_id][user_id.to_s] = @team_invitation.organization.id
      end

      # And redirect
      redirect_to manage_path, notice: "You have joined #{@team_invitation.organization.name}", status: :see_other
    end

    private

    def set_team_invitation
      @team_invitation = TeamInvitation.find_by(token: params[:token])
      return if @team_invitation

      redirect_to root_path, alert: "Invalid or expired invitation"
    end

    def team_invitation_params
      params.require(:team_invitation).permit(:email)
    end
  end
end
