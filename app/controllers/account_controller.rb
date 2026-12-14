# frozen_string_literal: true

class AccountController < ApplicationController
  include ModeNeutralPage
  skip_before_action :show_my_sidebar
  before_action :set_account_sidebar
  before_action :set_profile, only: [ :set_default_profile, :archive_profile ]

  # Sign-in methods can't be changed by a superadmin acting as someone else.
  before_action :not_while_impersonating, only: %i[update_email update_password send_password_code]
  rate_limit to: 10, within: 10.minutes, only: %i[update_password update_email], name: "account-sign-in-methods", with: lambda {
    respond_to do |format|
      format.json { render json: { success: false, error: "Too many tries. Please try again in a few minutes." }, status: :too_many_requests }
      format.any { redirect_to account_path, alert: "Too many tries. Please try again in a few minutes." }
    end
  }

  # Rate limit: can only change email once per 24 hours
  EMAIL_CHANGE_COOLDOWN = 24.hours

  def show
    @person = Current.user.person
    @app_sessions = Current.user.app_sessions.live.order(last_used_at: :desc)
    @other_sessions = Current.user.sessions.where.not(id: Current.session.id).order(created_at: :desc)
  end

  def update
    if Current.user.update(user_params)
      redirect_to account_path, notice: "Account updated successfully."
    else
      render :show, status: :unprocessable_content
    end
  end

  # Changing the sign-in email takes two posts from the Account page's modal:
  # the new address (we email it a 6-digit code), then the address again with
  # the code. Only the second changes anything, so the account's email is
  # always an address its owner has proved they receive mail at.
  def update_email
    new_email = params[:email_address].to_s.delete("\0").strip.downcase

    # Check rate limit
    if Current.user.email_changed_at.present? && Current.user.email_changed_at > EMAIL_CHANGE_COOLDOWN.ago
      render json: { success: false, error: "You've changed your email too recently. Please try again later." }, status: :unprocessable_content
      return
    end

    # Check if email is same as current
    if new_email == Current.user.email_address
      render json: { success: false, error: "This is already your email address." }, status: :unprocessable_content
      return
    end

    # Check if email already exists
    if User.where.not(id: Current.user.id).exists?(email_address: new_email)
      render json: { success: false, error: "An account with this email address already exists." }, status: :unprocessable_content
      return
    end

    probe = User.new_unclaimed(email_address: new_email)
    unless probe.valid?
      render json: { success: false, error: "That doesn't look like an email address we can use. Check it and try again." }, status: :unprocessable_content
      return
    end

    if params[:code].blank?
      result = SignIn::Code.deliver(email: new_email, purpose: "change_email", user: Current.user, ip_address: request.remote_ip)
      if result == :too_many
        render json: { success: false, error: "We've sent that address several codes in the last hour. Use the newest one, or try again later." }, status: :unprocessable_content
      else
        render json: { success: true, needs_code: true, email_address: new_email, lifetime: SignIn::Code.lifetime_in_words }
      end
      return
    end

    status, _record = SignIn::Code.redeem(email: new_email, purpose: "change_email", code: params[:code])
    unless status == :ok
      error = { wrong: "That code doesn't match. Check the email and try again.",
                expired: "That code has expired or was already used. Request a new one.",
                locked: "That code has had too many tries. Request a new one." }[status]
      render json: { success: false, error: error }, status: :unprocessable_content
      return
    end

    # Get profile IDs to update
    profile_ids_to_update = params[:profile_ids] || []

    ActiveRecord::Base.transaction do
      old_email = Current.user.email_address

      # Update user email. The code just proved the new address.
      Current.user.update!(email_address: new_email, email_changed_at: Time.current, email_verified_at: Time.current)

      # Update selected profile emails
      if profile_ids_to_update.any?
        Current.user.people.where(id: profile_ids_to_update).each do |person|
          person.update!(email: new_email) if person.email == old_email
        end
      end
    end

    render json: { success: true, message: "Email updated successfully." }
  rescue ActiveRecord::RecordInvalid => e
    render json: { success: false, error: e.record.errors.full_messages.join(", ") }, status: :unprocessable_content
  end

  # Choosing a first password, or changing it (Sign-in methods). Being signed
  # in isn't enough to change how an account is signed in to: the person
  # proves it's them with their current password, or with a 6-digit code sent
  # to their email (the only way for someone who never chose a password, and
  # the way for someone who forgot theirs).
  def choose_password
    @with_code = params[:with] == "code" || !Current.user.password_chosen?
    @code_sent = session[:password_code_sent]
  end

  def send_password_code
    result = SignIn::Code.deliver(email: Current.user.email_address, purpose: "change_password", user: Current.user,
                                  ip_address: request.remote_ip)
    session[:password_code_sent] = result.to_s
    redirect_to choose_password_account_path(with: "code")
  end

  def update_password
    user = Current.user
    @with_code = params[:with] == "code" || !user.password_chosen?
    @code_sent = session[:password_code_sent]

    # The new password first, so a code isn't used up on a password that
    # doesn't meet the rules.
    user.password = params[:password].to_s.delete("\0")
    unless user.password.present? && user.valid?
      @password_errors = user.password.present? ? user.errors.full_messages.to_sentence : "Enter a new password"
      user.restore_attributes
      return render(:choose_password, status: :unprocessable_content)
    end

    proved, problem = prove_for_password_change(user)
    unless proved
      @proof_problem = problem
      user.restore_attributes
      return render(:choose_password, status: :unprocessable_content)
    end

    user.email_verified_at = Time.current if @with_code
    user.save!
    session.delete(:password_code_sent)
    redirect_to account_path, notice: "Your password is saved, and you're signed out everywhere else."
  end

  def profiles
    @profiles = Current.user.people.active.order(:created_at)
    @default_profile = Current.user.default_person
    @groups = Current.user.person&.groups&.active&.includes(:group_memberships) || []
  end

  def create_profile
    @profile = Person.new(profile_params)
    @profile.user = Current.user
    @profile.email = Current.user.email_address if @profile.email.blank?

    if @profile.save
      if params[:set_as_default] == "1" || Current.user.people.active.count == 1
        Current.user.set_default_person!(@profile)
      end
      redirect_to account_profiles_path, notice: "Profile created successfully."
    else
      @profiles = Current.user.people.active.order(:created_at)
      @default_profile = Current.user.default_person
      render :profiles, status: :unprocessable_content
    end
  end

  def set_default_profile
    Current.user.set_default_person!(@profile)
    redirect_to account_profiles_path, notice: "\"#{@profile.name}\" is now your default profile."
  end

  def archive_profile
    if @profile.default_profile? && Current.user.people.active.count == 1
      redirect_to account_profiles_path, alert: "You cannot archive your only profile."
      return
    end

    if @profile.default_profile?
      new_default = Current.user.people.active.where.not(id: @profile.id).order(:created_at).first
      Current.user.update!(default_person: new_default)
    end

    @profile.archive!
    redirect_to account_profiles_path, notice: "Profile archived."
  end

  def notifications
    # Ticketing: the organizations where this person is a manager, each with
    # the email plan the organization gave them (TicketingNotifications).
    @ticketing_plans = Current.user.accessible_organizations.filter_map do |organization|
      settings = TicketingNotifications.new(organization)
      recipient = settings.recipient("user:#{Current.user.id}")
      [ organization, recipient ] if recipient
    end
    # Ticket sales of a connected contract that an organization chose to
    # notify them of: theirs to switch off, and back on (LinkedSaleNotices).
    @linked_sale_switches = LinkedSaleNotices.switches_for(Current.user).to_a
    # The Scouting Report goes to the people who run organizations: its
    # switch shows for an owner or a manager.
    @gets_scouting_report = Organization.where(owner_id: Current.user.id).exists? ||
                            Current.user.organization_roles.where(company_role: "manager").exists?
  end

  # Email notification preferences. Only the keys a form sends change, so a
  # form showing some of them (the app's /my/account) never switches the rest
  # off. Each toggle sends a hidden "0" before its checkbox, so an unchecked
  # box still arrives.
  def update_notifications
    notification_params = params[:notifications] || {}
    User::NOTIFICATION_PREFERENCE_KEYS.each do |key|
      next unless notification_params.key?(key)

      if key == "message_digest"
        # message_digest is a direct column, not in notification_preferences
        Current.user.message_digest_enabled = (notification_params[key] == "1")
      else
        enabled = notification_params[key] == "1"
        Current.user.set_notification_preference(key, enabled)
      end
    end

    # Their own switch for a connected contract's ticket sales.
    (params[:linked_sales]&.to_unsafe_h || {}).each { |id, on| LinkedSaleNotices.set_muted!(Current.user, id, on != "1") }

    # V1.1's groups: Push and Email per group (NotificationGroups).
    Current.user.set_notification_switches(push: params[:push]&.to_unsafe_h || {}, email: params[:email]&.to_unsafe_h || {})

    # The Scouting Report's email: off stops it, on starts it again. The
    # link at the foot of each issue does the same (ScoutingReportsController).
    if params.key?(:scouting_report)
      wanted = params[:scouting_report] == "1"
      Current.user.scouting_report_stopped_at = wanted ? nil : (Current.user.scouting_report_stopped_at || Time.current)
    end

    back = params[:return_to] == my_account_path ? my_account_path : account_notifications_path
    if Current.user.save
      redirect_to back, notice: "Notification settings saved."
    else
      redirect_to back, alert: "Failed to update notification preferences."
    end
  end

  def organizations
    @person = Current.user.person
    @people = Current.user.people.active.order(:created_at).to_a
    people_ids = @people.map(&:id)

    # Get groups from all profiles
    @groups = Group.active
                   .joins(:group_memberships)
                   .where(group_memberships: { person_id: people_ids })
                   .distinct
                   .order(:name)
                   .to_a
    group_ids = @groups.map(&:id)

    # Find all organizations the user is connected to via talent pools
    production_ids = Set.new

    # Productions via person memberships
    person_production_ids = TalentPoolMembership
      .where(member_type: "Person", member_id: people_ids)
      .joins(:talent_pool)
      .pluck("talent_pools.production_id")
    production_ids.merge(person_production_ids)

    # Productions via group memberships
    if group_ids.any?
      group_production_ids = TalentPoolMembership
        .where(member_type: "Group", member_id: group_ids)
        .joins(:talent_pool)
        .pluck("talent_pools.production_id")
      production_ids.merge(group_production_ids)
    end

    # Get all organizations from these productions
    org_ids = Production.where(id: production_ids).pluck(:organization_id).uniq

    # Also include organizations from organization_roles (team memberships)
    team_org_ids = Current.user.organization_roles.pluck(:organization_id)
    org_ids = (org_ids + team_org_ids).uniq

    # Also include organizations from people's directory memberships (HABTM)
    if people_ids.any?
      people_org_ids = Organization.joins(:people).where(people: { id: people_ids }).pluck(:id)
      org_ids = (org_ids + people_org_ids).uniq
    end

    @organizations = Organization.where(id: org_ids).includes(:productions, logo_attachment: :blob).order(:name)

    # Build lookup of connection types for each org
    @organization_connections = {}
    @organizations.each do |org|
      connections = {
        as_talent: false,
        as_team: false,
        production_count: 0,
        people: [],
        groups: []
      }

      # Check team membership
      if Current.user.organization_roles.exists?(organization_id: org.id)
        connections[:as_team] = true
      end

      # Check talent pool memberships
      org_production_ids = org.productions.pluck(:id)
      talent_pools = TalentPool.where(production_id: org_production_ids)

      @people.each do |person|
        if TalentPoolMembership.exists?(talent_pool: talent_pools, member: person)
          connections[:as_talent] = true
          connections[:people] << person
        end
      end

      @groups.each do |group|
        if TalentPoolMembership.exists?(talent_pool: talent_pools, member: group)
          connections[:as_talent] = true
          connections[:groups] << group
        end
      end

      connections[:production_count] = org_production_ids.count
      @organization_connections[org.id] = connections
    end
  end

  # Signs one phone out of the app; its token stops working at once.
  def sign_out_app
    session = Current.user.app_sessions.find(params[:id])
    session.destroy!
    redirect_to account_path, notice: "#{session.label} is signed out of the app."
  end

  # Signs one other browser or app phone out.
  def sign_out_session
    session = Current.user.sessions.where.not(id: Current.session.id).find(params[:id])
    session.destroy!
    redirect_to account_path, notice: "#{session.label} is signed out."
  end

  # Signs out everywhere but here: every other browser, app phone and API
  # sign-in.
  def sign_out_elsewhere
    Current.user.sessions.where.not(id: Current.session.id).destroy_all
    Current.user.app_sessions.destroy_all
    redirect_to account_path, notice: "You're signed out everywhere but here."
  end

  # Delete my account, from the website or the app (Apple requires the app to
  # offer it). It's a request: the superadmins get an email and finish it
  # within 30 days from the person's Superadmin page, keeping the payout and
  # tax records the law needs. Until then it can be taken back.
  def request_deletion
    user = Current.user
    unless user.deletion_requested_at
      user.update!(deletion_requested_at: Time.current)
      AccountDeletionRequest.notify_superadmins(user, from_app: turbo_native_app?, device: DeviceLabel.device_name(request.user_agent.to_s))
    end
    redirect_to account_path, notice: "We've got your request. Your account will be deleted within 30 days."
  end

  def cancel_deletion
    Current.user.update!(deletion_requested_at: nil)
    redirect_to account_path, notice: "Your account won't be deleted."
  end

  def leave_organization
    organization = Organization.find(params[:id])
    @people = Current.user.people.active.to_a
    people_ids = @people.map(&:id)

    # Get groups from all profiles
    group_ids = Group.active
                     .joins(:group_memberships)
                     .where(group_memberships: { person_id: people_ids })
                     .pluck(:id)

    # Get all production IDs for this organization
    production_ids = organization.productions.pluck(:id)
    talent_pool_ids = TalentPool.where(production_id: production_ids).pluck(:id)

    ActiveRecord::Base.transaction do
      # Remove talent pool memberships for all profiles
      TalentPoolMembership.where(talent_pool_id: talent_pool_ids, member_type: "Person", member_id: people_ids).destroy_all

      # Remove talent pool memberships for groups
      if group_ids.any?
        TalentPoolMembership.where(talent_pool_id: talent_pool_ids, member_type: "Group", member_id: group_ids).destroy_all
      end

      # Remove show assignments for this org's productions, for shows that
      # haven't happened yet. A show that has happened keeps who was in it,
      # and their attendance with it (Tim, 2026-12-13: "keep past shows").
      show_ids = Show.where(production_id: production_ids).pluck(:id)
      upcoming_show_ids = Show.where(id: show_ids).where("date_and_time IS NULL OR date_and_time >= ?", Time.current).pluck(:id)
      ShowPersonRoleAssignment.where(show_id: upcoming_show_ids, assignable_type: "Person", assignable_id: people_ids).destroy_all
      if group_ids.any?
        ShowPersonRoleAssignment.where(show_id: upcoming_show_ids, assignable_type: "Group", assignable_id: group_ids).destroy_all
      end

      # Remove audition requests
      AuditionRequest.where(requestable_type: "Person", requestable_id: people_ids)
                     .joins(:audition_cycle)
                     .where(audition_cycles: { production_id: production_ids })
                     .destroy_all

      if group_ids.any?
        AuditionRequest.where(requestable_type: "Group", requestable_id: group_ids)
                       .joins(:audition_cycle)
                       .where(audition_cycles: { production_id: production_ids })
                       .destroy_all
      end

      # Remove cast assignment stages
      CastAssignmentStage.where(assignable_type: "Person", assignable_id: people_ids, talent_pool_id: talent_pool_ids).destroy_all
      if group_ids.any?
        CastAssignmentStage.where(assignable_type: "Group", assignable_id: group_ids, talent_pool_id: talent_pool_ids).destroy_all
      end

      # Remove role eligibilities
      RoleEligibility.where(member_type: "Person", member_id: people_ids)
                     .joins(:role)
                     .where(roles: { production_id: production_ids })
                     .destroy_all

      if group_ids.any?
        RoleEligibility.where(member_type: "Group", member_id: group_ids)
                       .joins(:role)
                       .where(roles: { production_id: production_ids })
                       .destroy_all
      end

      # Remove vacancy invitations: for a vacancy in one of these shows, or
      # one that covers one of them (role_vacancy_shows, for linked dates).
      vacancies = RoleVacancy.where(show_id: show_ids)
                             .or(RoleVacancy.where(id: RoleVacancyShow.where(show_id: show_ids).select(:role_vacancy_id)))
      RoleVacancyInvitation.where(person_id: people_ids, role_vacancy_id: vacancies.select(:id)).destroy_all

      # Remove show availabilities
      ShowAvailability.where(available_entity_type: "Person", available_entity_id: people_ids, show_id: show_ids).destroy_all
      if group_ids.any?
        ShowAvailability.where(available_entity_type: "Group", available_entity_id: group_ids, show_id: show_ids).destroy_all
      end
    end

    redirect_to account_organizations_path, notice: "You have been removed from #{organization.name}."
  end

  private

  def set_account_sidebar
    @show_account_sidebar = true
  end

  def not_while_impersonating
    return unless impersonating?

    respond_to do |format|
      format.json { render json: { success: false, error: "Sign-in methods can't be changed while you're acting as someone else." }, status: :forbidden }
      format.any { redirect_to account_path, alert: "Sign-in methods can't be changed while you're acting as someone else." }
    end
  end

  # [true, nil] when the person proved it's them, or [false, what to show].
  def prove_for_password_change(user)
    if @with_code
      status, _record = SignIn::Code.redeem(email: user.email_address, purpose: "change_password", code: params[:code])
      return [ true, nil ] if status == :ok

      [ false, { wrong: "That code doesn't match. Check the email and try again.",
                 expired: "That code has expired or was already used. Send a new code below.",
                 locked: "That code has had too many tries. Send a new code below." }[status] ]
    elsif User.authenticate_by(email_address: user.email_address, password: params[:current_password].to_s.delete("\0"))
      [ true, nil ]
    else
      [ false, "That isn't your current password. Try again, or use a code instead." ]
    end
  end

  def set_profile
    @profile = Current.user.people.find(params[:id])
  end

  def user_params
    params.require(:user).permit(:email_address)
  end

  def profile_params
    params.require(:person).permit(:name, :email, :pronouns)
  end
end
