# frozen_string_literal: true

class User < ApplicationRecord
  # Multi-profile support: users can have multiple person profiles
  has_many :people, dependent: :nullify
  # Sync my calendar: their private link, their Google connection, and switches.
  has_one :personal_calendar, dependent: :destroy
  belongs_to :default_person, class_name: "Person", optional: true

  has_secure_password

  # How long a password-reset link works. The sign-in pages quote this, so
  # change it here and the copy follows. The block invalidates the token when
  # password_digest changes (i.e., when password is reset).
  PASSWORD_RESET_LINK_LIFETIME = 2.hours

  generates_token_for :password_reset, expires_in: PASSWORD_RESET_LINK_LIFETIME do
    password_digest
  end

  # Sign-in methods beyond the password: connected Apple and Google accounts
  # (UserIdentity) and the 6-digit codes we email (SignInCode).
  has_many :identities, class_name: "UserIdentity", dependent: :destroy
  has_many :sign_in_codes, dependent: :delete_all
  # Apple and Google connected as ways in. Destroying one revokes it with Apple.
  has_many :user_identities, dependent: :destroy
  has_many :passkeys, dependent: :destroy
  before_save :stamp_password_set_at, if: :will_save_change_to_password_digest?

  has_many :sessions, dependent: :destroy
  # The app's signed-in phones (AppSession). A new password ends them all, and
  # every web sign-in but the one making the change (the iOS app signs in
  # through the web, so its phones are web sessions too).
  has_many :app_sessions, dependent: :destroy
  has_many :device_tokens, dependent: :destroy
  has_many :notifications, dependent: :delete_all
  after_update :end_other_sign_ins, if: :saved_change_to_password_digest?

  has_many :organization_roles, dependent: :destroy
  has_many :organizations, through: :organization_roles
  has_many :production_permissions, dependent: :destroy
  has_many :production_notification_settings, dependent: :destroy
  has_many :email_logs, dependent: :destroy
  has_many :audition_request_votes, dependent: :destroy
  has_many :audition_votes, dependent: :destroy

  # Message subscriptions - threads the user is subscribed to
  has_many :message_subscriptions, dependent: :destroy
  # Everything else that points at users with a NOT NULL foreign key must go
  # with the user, or user.destroy! (superadmin's suspicious-people sweep,
  # account deletion) raises PG::ForeignKeyViolation.
  has_many :message_reactions, dependent: :destroy
  has_many :message_poll_votes, dependent: :destroy
  has_many :audition_wizard_states, dependent: :destroy
  has_many :email_batches, dependent: :destroy
  has_many :course_registrations, dependent: :nullify

  # Messaging - messages addressed to any of user's People
  def received_messages
    person_ids = people.pluck(:id)
    Message.joins(:message_recipients).where(message_recipients: { recipient_type: "Person", recipient_id: person_ids })
  end

  # A phone with the app checked in this month with notifications on, so new
  # messages reach them straight away (the unread-messages email waits longer).
  def push_enabled?
    device_tokens.recent.exists?
  end

  def unread_message_count
    # Sum unread counts across all active, non-archived subscriptions
    # (optimized via counter cache)
    message_subscriptions.active.not_archived.sum(:unread_count)
  end

  # Open-task counts (availability + sign-ups + questionnaires) for the nav
  # badge and dashboard summary card. Memoized so both render from one
  # computation per request. Full logic lives in TaskListService — the same
  # code that builds the My Tasks page, so the badge can't disagree with it.
  def open_task_counts
    @open_task_counts ||= TaskListService.new(self, include_details: false).counts
  end

  def open_tasks_count
    open_task_counts[:total]
  end

  # Get root messages for threads user is subscribed to
  def subscribed_message_threads
    Message.where(id: message_subscriptions.active.not_archived.pluck(:message_id))
  end

  normalizes :email_address, with: ->(e) { e.strip.downcase }
  validates :email_address, presence: true, uniqueness: { case_sensitive: false },
                            format: { with: URI::MailTo::EMAIL_REGEXP, message: "must be a valid email address" }
  validates :password, length: { minimum: 8, maximum: 72, message: "must be between 8 and 72 characters" },
                       format: { with: /\A\S.*\S\z|\A\S\z/, message: "cannot be only whitespace" },
                       if: -> { password.present? }
  validate :password_complexity, if: -> { password.present? }
  validate :email_not_malicious
  validate :email_dots_valid, if: :will_save_change_to_email_address?

  SUPERADMIN_EMAILS = [ "boisvert@gmail.com", "andiewonnacott@gmail.com" ].freeze

  # Generate a secure random password that meets complexity requirements
  # (uppercase, lowercase, number, special character). Only this model calls
  # it (spec/models/user_spec.rb checks): everything else goes through
  # create_unclaimed! or forget_password!, which also record that nobody
  # chose it.
  def self.generate_secure_password
    "#{SecureRandom.hex(8)}A!1a"
  end

  # An account for someone who hasn't chosen a password: a person an
  # organization added, or a new person who signs in with a code. The column
  # can't be empty, so it holds a random password nobody knows, and
  # password_set_at stays empty to say so.
  def self.new_unclaimed(**attributes)
    new(**attributes).tap(&:forget_password)
  end

  def self.create_unclaimed!(**attributes)
    new_unclaimed(**attributes).tap(&:save!)
  end

  # Replace the password with a random one nobody knows.
  def forget_password
    @password_not_chosen = true
    self.password = self.class.generate_secure_password
    self.password_set_at = nil
  end

  def forget_password!
    forget_password
    save!
  end

  # Did this person choose a password? Decides which step the sign-in screen
  # shows (their password, or a code), never what is safe: the backfill was a
  # guess, so a right password always signs in whatever this says.
  def password_chosen?
    password_set_at.present?
  end

  # The account's WebAuthn user handle, which every passkey for it carries:
  # random, made the first time a passkey is, so no passkey holds the
  # account's database id or email.
  def webauthn_handle
    webauthn_id.presence || begin
      update_column(:webauthn_id, WebAuthn.generate_user_id)
      webauthn_id
    end
  end

  # Has this person ever got into their account? False for someone an
  # organization added who has never signed in.
  def claimed?
    last_seen_at.present? || email_verified_at.present?
  end

  # Returns the user's primary person profile
  # Priority: default_person if set, otherwise the first active profile by creation date
  def primary_person
    default_person || people.where(archived_at: nil).order(:created_at).first
  end

  # Backward compatibility alias - returns the primary person profile
  # This allows existing code using Current.user.person to continue working
  def person
    primary_person
  end

  # Assign a person as the default profile
  def set_default_person!(person)
    return unless people.include?(person)

    update!(default_person: person)
  end

  def email_not_malicious
    return if email_address.blank?

    # Reject emails with special characters commonly used in injection attacks
    if email_address.match?(/[\x00-\x1f\x7f<>"'`\\;|&$(){}\[\]]/)
      errors.add(:email_address, "contains invalid characters")
    end
    # Reject emails that look like command injection attempts (whole words only)
    return unless email_address.match?(/\b(bin|cat|etc|passwd|wget|curl|bash|exec|eval)\b/i)

    errors.add(:email_address, "is not valid")
  end

  # Two dots in a row, or a dot at either end of the name before the @,
  # isn't a real address: no mail provider accepts it (Tim, 2026-11-13). The
  # bot sign-ups ("j.u.s.ti.n..t.g9@gmail.com") all looked like this, and
  # Mailgun refused every one. Only checked when the address changes, so
  # accounts that already have one can still be saved.
  def email_dots_valid
    local, domain = email_address.to_s.split("@", 2)
    return if local.blank? || domain.blank?
    return unless local.include?("..") || local.start_with?(".") || local.end_with?(".") || domain.include?("..")

    errors.add(:email_address, "must be a valid email address")
  end

  # Returns the role for the current organization (default role)
  # Returns all organizations the user has access to on the manage side.
  # Includes orgs from organization_roles PLUS orgs where the user is a reviewer
  # for an active audition cycle (even without an org role).
  def accessible_organizations
    org_ids = organization_roles.pluck(:organization_id)

    # Add orgs where user is an explicit reviewer for an active audition cycle
    if person
      reviewer_org_ids = Organization.joins(productions: { audition_cycles: :audition_reviewers })
                                     .where(audition_cycles: { active: true })
                                     .where(audition_reviewers: { person_id: person.id })
                                     .pluck(:id)
      # An audition can be the organization's own, with no production, and
      # a production's can be reviewed by everyone in its talent pool.
      org_ids = (org_ids + reviewer_org_ids + reviewable_auditions(nil).pluck(:organization_id)).uniq
    end

    Organization.where(id: org_ids)
  end

  # Every production this person can open, in every organization (the one
  # Messages inbox sorts threads by hat with it; accessible_productions is the
  # current organization's only): all of an organization's active productions
  # where they're a manager or viewer, plus any they hold a permission on.
  def production_ids_everywhere
    role_org_ids = organization_roles.where(company_role: %w[manager viewer]).pluck(:organization_id)
    ids = Production.active.where(organization_id: role_org_ids).pluck(:id)
    ids += Production.active.where(id: production_permissions.select(:production_id)).pluck(:id)
    ids.uniq
  end

  # Returns the effective role for the current organization
  def default_role
    return nil unless Current.organization

    organization_roles.find_by(organization_id: Current.organization.id)&.company_role
  end

  # Check if user has any access to the current organization
  def has_access_to_current_company?
    return false unless Current.organization

    role = default_role
    # User has access if they have manager/viewer role, OR if they have "member" role with per-production permissions
    return true if %w[manager viewer].include?(role)

    # Check for production-specific permissions
    if role == "member"
      return true if production_permissions.joins(:production)
                                           .where(productions: { organization_id: Current.organization.id })
                                           .exists?
    end

    # Check if user is a reviewer for any active audition cycle in the org
    return true if reviewer_for_any_active_audition_cycle?
    # The organization's own audition has no production to be found through.
    return true if reviewable_auditions.exists?

    false
  end

  # The active auditions this person reviews without a place on the team
  # (Settings, Who reviews): chosen by name, or in the production's talent
  # pool when everyone in it reviews. In one organization, or in all of them
  # with nil. Reviewing opens the audition's own pages and nothing else in
  # its production (Tim, 2026-12-31).
  def reviewable_auditions(organization = Current.organization)
    return AuditionCycle.none unless person

    chosen = AuditionReviewer.where(person_id: person.id).select(:audition_cycle_id)
    pooled = AuditionCycle.where(reviewer_access_type: "all", production_id: person.talent_pool_productions.select(:id)).select(:id)
    scope = AuditionCycle.where(active: true)
    scope = scope.where(organization_id: organization.id) if organization
    scope.where(id: chosen).or(scope.where(id: pooled))
  end

  def reviews_audition?(audition)
    audition.present? && reviewable_auditions(audition.organization).exists?(id: audition.id)
  end

  # Returns the effective role for a specific production
  # Checks production-specific permission first, falls back to default role
  def role_for_production(production)
    return nil unless production

    # Check for production-specific permission (in memory when preloaded, so
    # per-production loops don't query per row)
    production_permission =
      if production_permissions.loaded?
        production_permissions.detect { |pp| pp.production_id == production.id }
      else
        production_permissions.find_by(production_id: production.id)
      end
    return production_permission.role if production_permission

    # Fall back to default role if not 'member'
    default = default_role
    default == "member" ? nil : default
  end

  # Check if user is manager for a specific production
  def manager_for_production?(production)
    role_for_production(production) == "manager"
  end

  # Legacy method - checks default role for the organization
  def manager?
    default_role == "manager"
  end

  # Returns all productions the user has access to in the current organization
  # Eager loads logo attachments for efficient rendering in navigation
  # Excludes archived productions by default
  def accessible_productions(archived: false)
    return Production.none unless Current.organization

    # Start with active (non-archived) productions — or, for the Archived view
    # on the Productions page, only the archived ones.
    base_scope = archived ? Current.organization.productions.archived : Current.organization.productions.active

    # If user has manager or viewer as default role, they have access to all productions
    role = default_role
    if %w[manager viewer].include?(role)
      base_scope.includes(posters: { image_attachment: :blob })
    else
      # Only the productions they hold a permission on. Reviewing an
      # audition doesn't open its production.
      permission_production_ids = production_permissions.where(
        production_id: base_scope.pluck(:id)
      ).pluck(:production_id)

      base_scope.where(id: permission_production_ids).includes(posters: { image_attachment: :blob })
    end
  end

  # The accessible productions this user manages (role_for_production is
  # "manager"): a production permission wins over the organization role, so
  # an organization manager who's a viewer on one production doesn't manage
  # it. For hiding what viewers can't do (Tim, 2026-10-17).
  def managed_productions(archived: false)
    scope = accessible_productions(archived: archived)
    if default_role == "manager"
      scope.where.not(id: production_permissions.where(role: "viewer").select(:production_id))
    else
      scope.where(id: production_permissions.where(role: "manager").select(:production_id))
    end
  end

  # Authorization check for a single production. Unlike accessible_productions
  # (which powers dropdowns/lists and is intentionally limited to *active*
  # productions), this answers "is the user allowed to open this production?" and
  # so includes archived productions — managers/viewers can still open past shows,
  # money, casting, etc. Used by the manage access guards.
  def can_access_production?(production)
    return false unless production
    return false unless Current.organization && production.organization_id == Current.organization.id

    # Managers and viewers can open any production in the org, archived or not.
    return true if %w[manager viewer].include?(default_role)

    # Otherwise, only an explicit production permission grants entry.
    # Reviewing its audition opens that audition (reviews_audition?), not
    # the production.
    production_permissions.where(production_id: production.id).exists?
  end

  # Returns productions where user is a reviewer for an active audition cycle
  def productions_with_reviewer_access
    return Production.none unless person
    return Production.none unless Current.organization

    # Collect all production IDs where user has reviewer access
    production_ids = []

    # 1. Productions where user is explicitly listed as a reviewer
    specific_reviewer_ids = Production.joins(audition_cycles: :audition_reviewers)
                                      .where(organization_id: Current.organization.id)
                                      .where(audition_cycles: { active: true })
                                      .where(audition_reviewers: { person_id: person.id })
                                      .pluck(:id)
    production_ids.concat(specific_reviewer_ids)

    # 2. Productions where reviewer_access_type is 'all' and user is in talent pool
    talent_pool_production_ids = person.talent_pool_productions
                                       .where(organization_id: Current.organization.id)
                                       .joins(:audition_cycles)
                                       .where(audition_cycles: { active: true, reviewer_access_type: "all" })
                                       .pluck(:id)
    production_ids.concat(talent_pool_production_ids)

    # 3. Productions where reviewer_access_type is 'managers' and user has production team access
    team_production_ids = productions_with_team_access
                          .where(organization_id: Current.organization.id)
                          .joins(:audition_cycles)
                          .where(audition_cycles: { active: true, reviewer_access_type: "managers" })
                          .pluck(:id)
    production_ids.concat(team_production_ids)

    Production.where(id: production_ids.uniq)
  end

  # Check if user is a reviewer for any active audition cycle in the current org
  def reviewer_for_any_active_audition_cycle?
    productions_with_reviewer_access.exists?
  end

  # Check if user can review a specific audition cycle
  def can_review_audition_cycle?(audition_cycle)
    return false unless audition_cycle
    return true if role_for_production(audition_cycle.production).present?

    case audition_cycle.reviewer_access_type
    when "managers"
      # Only production team members (managers/viewers) - already checked above
      false
    when "all"
      # Anyone in the talent pool
      person&.in_talent_pool_for?(audition_cycle.production)
    when "specific"
      # Only specific reviewers
      person && audition_cycle.reviewer_people.include?(person)
    else
      false
    end
  end

  # Helper: productions where user has team access (global or production-specific)
  def productions_with_team_access
    role = default_role
    if %w[manager viewer].include?(role)
      Current.organization.productions
    else
      Production.where(id: production_permissions.select(:production_id))
    end
  end

  def superadmin?
    SUPERADMIN_EMAILS.include?(email_address.to_s.downcase)
  end

  # True when any of the user's active profiles is assigned to a house shift.
  def has_assigned_shifts?
    ShiftAssignment.where(person_id: people.active.select(:id)).exists?
  end

  # True when any of the user's active profiles is on an org's house staff.
  def on_staff?
    OrganizationStaffMember.active.where(person_id: people.active.select(:id)).exists?
  end

  # Drives the "My Shifts" nav entry (Staffing module). Anyone on staff sees it
  # so they can set their availability — even before they're assigned anything.
  # Also covers a stray assignment for someone since removed from staff.
  def shows_my_shifts?
    on_staff? || has_assigned_shifts?
  end

  # Whether a theater with ticketing switched on has given this user door
  # access (Ticketing settings → Door access) — drives the "Door" nav entry.
  # Managers reach the door from Ticketing instead.
  def works_the_door?
    return @works_the_door if defined?(@works_the_door)

    @works_the_door = TicketingAccessGrant.active.where(user_id: id)
                                          .joins(organization: :ticketing_profile)
                                          .where(ticketing_profiles: { enabled: true }).exists?
  end

  # Whether any of this user's people are the backing Person of a contractor with
  # a contract — drives the "My Contracts" nav entry.
  # A producer or performer a theater shares ticket sales with (the My
  # sidebar's Ticket Sales).
  def sees_ticket_sales?
    return @sees_ticket_sales if defined?(@sees_ticket_sales)

    @sees_ticket_sales = TicketSalesAccess.listings_for(self).exists?
  end

  # As the contractor's person or as a contract person (Contract.visible_to).
  def has_contracts?
    Contract.visible_to(self).exists?
  end


  # Notification preferences - all default to true (opted in)
  NOTIFICATION_PREFERENCE_KEYS = %w[
    vacancy_invitations
    audition_invitations
    group_invitations
    message_digest
  ].freeze

  def notification_enabled?(key)
    # Default to true if not explicitly set to false
    notification_preferences[key.to_s] != false
  end

  def set_notification_preference(key, enabled)
    self.notification_preferences = notification_preferences.merge(key.to_s => enabled)
  end

  # Notifications (V1.1 plan §9). Per group, Push and Email, stored under
  # notification_preferences["push"] and ["email"]; a group with nothing set
  # uses its default (NotificationGroups). A group's Email stands for the older
  # keys it replaced (legacy_email), so the emails that read those keep
  # honoring the choice. Email by plan (ticketing) isn't the person's to set.
  def notification_push?(group_key)
    group = NotificationGroups.find(group_key)
    stored = notification_preferences.dig("push", group.key)
    stored.nil? ? group.push_default : stored
  end

  def notification_email?(group_key)
    group = NotificationGroups.find(group_key)
    return true if group.email == :always
    return false unless group.email == :person

    legacy = group.legacy_email.first
    return notification_enabled?(legacy) if legacy

    stored = notification_preferences.dig("email", group.key)
    stored.nil? ? group.email_default : stored
  end

  # New messages: push stays on unless switched off; email is the digest.
  def message_push? = notification_preferences.dig("push", "messages") != false

  def set_notification_switches(push: {}, email: {})
    prefs = notification_preferences.deep_dup
    push.each do |key, on|
      next unless key.to_s == "messages" || NotificationGroups.keys.include?(key.to_s)

      (prefs["push"] ||= {})[key.to_s] = ActiveModel::Type::Boolean.new.cast(on)
    end
    email.each do |key, on|
      next unless NotificationGroups.keys.include?(key.to_s)

      group = NotificationGroups.find(key)
      next unless group.email == :person

      value = ActiveModel::Type::Boolean.new.cast(on)
      if group.legacy_email.any?
        group.legacy_email.each { |legacy| prefs[legacy] = value }
      else
        (prefs["email"] ||= {})[group.key] = value
      end
    end
    self.notification_preferences = prefs
  end

  def unread_notification_count
    notifications.understood.unread.count
  end

  # Intro guides (shared/_intro_guide). Three states per key: absent means the
  # guide falls back to its own default visibility, "active" and "dismissed"
  # are explicit choices. The dual default lets the home "what's next" panel
  # stay hidden until a production is created, while page intros show up front.
  def guide_dismissed?(key)
    dismissed_guides[key.to_s] == "dismissed"
  end

  def guide_active?(key)
    dismissed_guides[key.to_s] == "active"
  end

  def guide_visible?(key, default_visible: true)
    return true if guide_active?(key)
    return false if guide_dismissed?(key)
    default_visible
  end

  def dismiss_guide!(key)
    update!(dismissed_guides: dismissed_guides.merge(key.to_s => "dismissed"))
  end

  def activate_guide!(key)
    update!(dismissed_guides: dismissed_guides.merge(key.to_s => "active"))
  end

  # How many productions the picker's "recently used" memory holds.
  RECENT_PRODUCTIONS_LIMIT = 8

  # Move a production to the front of this user's recently-used list. Called on
  # every production-scoped page view, so it skips the write when the order
  # wouldn't change and bypasses callbacks/updated_at.
  def touch_recent_production(production_id)
    production_id = production_id.to_i
    ids = Array(recent_production_ids).map(&:to_i)
    return if ids.first == production_id

    ids = ([ production_id ] + (ids - [ production_id ])).first(RECENT_PRODUCTIONS_LIMIT)
    update_column(:recent_production_ids, ids)
  end

  private

  # Any password saved through the ordinary setter was chosen by the person.
  # forget_password is the one way to save a password nobody chose.
  def stamp_password_set_at
    self.password_set_at = Time.current unless @password_not_chosen
    @password_not_chosen = false
  end

  def end_other_sign_ins
    app_sessions.destroy_all
    sessions.where.not(id: Current.session&.id).destroy_all
  end

  def password_complexity
    return unless password.present?

    errors.add(:password, "must include at least one uppercase letter") unless password.match?(/[A-Z]/)
    errors.add(:password, "must include at least one lowercase letter") unless password.match?(/[a-z]/)
    errors.add(:password, "must include at least one number") unless password.match?(/[0-9]/)
    errors.add(:password, "must include at least one special character") unless password.match?(/[^A-Za-z0-9]/)
  end
end
