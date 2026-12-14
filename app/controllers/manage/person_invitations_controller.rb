# frozen_string_literal: true

module Manage
  class PersonInvitationsController < Manage::ManageController
    allow_unauthenticated_access only: %i[accept do_accept decline]

    skip_before_action :require_current_organization, only: %i[accept do_accept decline]
    skip_before_action :show_manage_sidebar

    include InvitationSignIn

    before_action :set_person_invitation, only: %i[accept do_accept decline]
    # A link that was accepted or declined is spent. It used to work forever,
    # and for someone not signed in it chose a new password for the account
    # at that address each time.
    before_action :stop_used_invitation, only: %i[accept do_accept decline]

    def accept
      @invited_user = invited_user
      # Already signed in with the invited address: one tap.
      @existing_user = signed_in_to_invited_address?
      # Otherwise the page chooses a password only for an account nobody has
      # used yet, from a link that is still new.
      @must_sign_in = !@existing_user && must_prove_account?(@invited_user)
    end

    def do_accept
      # Check if existing user is already signed in with matching email
      if signed_in_to_invited_address?
        user = Current.user
        person = user.person

        # Ensure the person is in the organization (if invitation has one)
        if @person_invitation.organization && !person.organizations.include?(@person_invitation.organization)
          person.organizations << @person_invitation.organization
        end

        # Add to talent pool if invitation was for a talent pool
        if @person_invitation.talent_pool && !@person_invitation.talent_pool.people.exists?(person.id)
          @person_invitation.talent_pool.people << person
        end

        # Mark the invitation as accepted
        @person_invitation.update(accepted_at: Time.current)

        # Mark the invitation as accepted and redirect to dashboard
        if @person_invitation.organization
          redirect_to my_dashboard_path, notice: "You've joined #{@person_invitation.organization.name}!", status: :see_other
        else
          redirect_to my_dashboard_path, notice: "Invitation accepted!", status: :see_other
        end
        return
      end

      # Not signed in - need to handle password
      user = invited_user
      person = Person.find_by(email: @person_invitation.email.downcase)

      if user && user.authenticate(params[:password].to_s)
        # The submitted password already matches this account (they typed their
        # existing password) — proceed to the linking below without touching it.
      elsif must_prove_account?(user)
        # An account somebody already uses, or a link past its lifetime:
        # holding the link is not enough. They sign in (their password, or a
        # code to the invited address) and come back; the password is never
        # replaced from here.
        @invited_user = user
        @must_sign_in = true
        @authentication_error = params[:password].present?
        render :accept, status: :unprocessable_content and return
      elsif user
        # An account nobody has used yet: the submission chooses its password
        # (the normal path for manager-created accounts).
        user.password = params[:password]
        # The invitation link came to this address, so opening it proves it.
        user.email_verified_at = Time.current
        unless user.valid?
          @user = user
          render :accept, status: :unprocessable_content and return
        end
        user.save!
      else
        # This shouldn't happen - user should exist when person invitation is
        # created. But handle it gracefully: create the full account (User +
        # Person, adopting an unclaimed Person with this email).
        result = AccountCreator.call(email: @person_invitation.email.downcase, password: params[:password])
        unless result.user.persisted?
          @user = result.user
          render :accept, status: :unprocessable_content and return
        end
        user = result.user
        person = result.person
      end

      # Ensure person exists and is linked to user
      if person
        # Link existing person to user if not already linked
        unless person.user
          person.user = user
          person.save!
        end
      else
        # Create a person for this invitation
        person = Person.new(
          email: @person_invitation.email.downcase,
          name: @person_invitation.email.split("@").first,
          user: user
        )
        person.save!
      end

      # Ensure the person is in the organization (if invitation has one)
      if @person_invitation.organization && !person.organizations.include?(@person_invitation.organization)
        person.organizations << @person_invitation.organization
      end

      # Add to talent pool if invitation was for a talent pool
      if @person_invitation.talent_pool && !@person_invitation.talent_pool.people.exists?(person.id)
        @person_invitation.talent_pool.people << person
      end

      # Mark the invitation as accepted
      @person_invitation.update(accepted_at: Time.current)

      # Sign the user in
      start_new_session_for user

      # And redirect appropriately
      if @person_invitation.organization
        redirect_to my_dashboard_path, notice: "Welcome to #{@person_invitation.organization.name}!", status: :see_other
      else
        redirect_to my_dashboard_path, notice: "Welcome to CocoScout! Your account is ready.", status: :see_other
      end
    end

    def decline
      @person_invitation.update(declined_at: Time.current)

      # If they're already logged in, redirect to dashboard
      if Current.user
        redirect_to my_dashboard_path, notice: "You've declined the invitation.", status: :see_other
      else
        redirect_to root_path, notice: "You've declined the invitation.", status: :see_other
      end
    end

    private

    def set_person_invitation
      @person_invitation = PersonInvitation.find_by(token: params[:token])
      return if @person_invitation

      redirect_to root_path, alert: "Invalid or expired invitation"
    end

    def stop_used_invitation
      return if @person_invitation.pending?

      if @person_invitation.accepted_at && signed_in_to_invited_address?
        redirect_to my_dashboard_path, notice: "You've already accepted this invitation.", status: :see_other
      elsif request.get?
        # The sign-in screen has no place for a message, so the page says it.
        render :used
      else
        redirect_to manage_accept_person_invitations_path(token: @person_invitation.token), status: :see_other
      end
    end

    def invited_user
      User.find_by(email_address: @person_invitation.email.downcase)
    end

    def signed_in_to_invited_address?
      authenticated? && Current.user.present? &&
        Current.user.email_address.downcase == @person_invitation.email.downcase
    end

    # Must whoever opened the link show the account is theirs before it does
    # anything? Yes once somebody has used the account (they have signed in,
    # or chose a password), and yes for any account once the link is old.
    def must_prove_account?(user)
      return true if @person_invitation.password_link_expired?

      user.present? && (user.claimed? || user.password_chosen?)
    end
  end
end
