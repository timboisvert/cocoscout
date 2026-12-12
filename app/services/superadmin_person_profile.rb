# frozen_string_literal: true

# What the superadmin person page shows to tell who someone is (Tim,
# 2026-12-12: "We'd love to see which organizations this person belongs to.
# Some kind of limited history of their person object would be good here").
#
# Read-only, and built from records the app already keeps: there is no audit
# trail, the signup intent lives only in the browser session, and a sign-in
# is kept only until it ends, so the page says what those records say and no
# more.
#
#   organizations  each organization once, with every way this person is
#                  tied to it, strongest first: team ties (owner, manager,
#                  roles, production team, staff, cast, contracts, courses
#                  taught, talent pools, Contacts, groups), then ties as an
#                  audience member (courses taken, audition requests,
#                  sign-ups, ticket purchases, mailing lists)
#   account_story  how the account came to be, in sentences that are true
#                  for every account (see the method)
#   history        the most recent events across those records, newest first
class SuperadminPersonProfile
  Tie = Data.define(:label, :side, :rank)
  OrganizationTies = Data.define(:organization, :ties)
  Event = Data.define(:at, :text)

  HISTORY_LIMIT = 15
  # Each kind of record gives at most this many events, so a busy cast member
  # or a regular ticket buyer doesn't fill the whole history by themselves.
  PER_SOURCE = 5
  # Events this close to the account's creation count as part of making it.
  AT_CREATION = 10.minutes
  # Accounts from before sign-in groundwork (2026-11-22) had password_set_at
  # backfilled to their creation, so it says nothing about how they began.
  SIGN_IN_GROUNDWORK = Time.zone.parse("2026-11-23")

  attr_reader :person, :user

  def initialize(person)
    @person = person
    @user = person.user
  end

  def organizations
    @organizations ||= begin
      ties = Hash.new { |hash, key| hash[key] = [] }
      collect_ties(ties)
      orgs = Organization.where(id: ties.keys).index_by(&:id)
      ties.filter_map do |org_id, list|
        org = orgs[org_id] or next
        OrganizationTies.new(organization: org, ties: list.uniq(&:label).sort_by(&:rank))
      end.sort_by { |row| [ row.ties.first.rank, row.organization.name.to_s.downcase ] }
    end
  end

  # Sentences, each true whatever the account's past. Nothing here guesses
  # who made an account: the history beside it shows what happened around then.
  def account_story
    return [ "This person has no account." ] unless user

    made = date(user.created_at)
    story = [ account_beginning(made) ]
    if person.created_at < user.created_at - AT_CREATION
      story << "The person record was made earlier, on #{date(person.created_at)}."
    end
    story
  end

  def history
    @history ||= history_sources.flat_map { |source| safely(source) { send(source) } }
                                .select(&:at)
                                .map { |event| event.with(text: sentence(event.text)) }
                                .uniq { |event| [ event.text, event.at.to_i / 60 ] } # one send to several lists
                                .sort_by(&:at).reverse
                                .first(HISTORY_LIMIT)
  end

  private

  def emails
    @emails ||= [ person.email, user&.email_address ].compact.map { |e| e.to_s.downcase }.uniq
  end

  def date(time)
    time.in_time_zone.strftime("%B %-d, %Y")
  end

  # A name can end a sentence ("Veronica!", "Acme Inc."), so each event's
  # full stop goes on only when nothing already ends it.
  def sentence(text)
    text = text.delete_suffix(".")
    text.match?(/[.!?]\z/) ? text : "#{text}."
  end

  def org_name(org)
    org&.name.presence || "an organization"
  end

  # One broken kind of record shouldn't take down the page Tim uses to look
  # someone up; in development and specs it raises so it gets fixed.
  def safely(name)
    yield
  rescue StandardError => e
    raise if Rails.env.local?

    Rails.logger.error("[SuperadminPersonProfile] person #{person.id} #{name}: #{e.class}: #{e.message}")
    []
  end

  def tie(ties, org_id, label, side, rank)
    ties[org_id] << Tie.new(label: label, side: side, rank: rank) if org_id
  end

  def names(list)
    list = list.compact.uniq
    return list.to_sentence if list.size <= 3

    "#{list.first(2).join(', ')}, and #{list.size - 2} more"
  end

  # ---- Organizations ----

  def collect_ties(ties)
    owned = []
    if user
      safely(:owner) do
        owned = Organization.where(owner_id: user.id).pluck(:id)
        owned.each { |id| tie(ties, id, "Owner", :team, 0) }
      end

      safely(:team) do
        user.organization_roles.each do |role|
          next if role.company_role == "member" # production team only, below
          next if owned.include?(role.organization_id) && role.company_role == "manager"

          role.access_labels.each { |label| tie(ties, role.organization_id, label, :team, label == "Manager" ? 1 : 2) }
        end
      end

      safely(:production_team) do
        user.production_permissions.includes(:production).map(&:production).compact
            .group_by(&:organization_id).each do |org_id, productions|
          # An owner or manager has every production already.
          next if ties[org_id].any? { |t| t.rank <= 1 }

          tie(ties, org_id, "Production team on #{names(productions.map(&:name))}", :team, 3)
        end
      end
    end

    safely(:staff) do
      person.organization_staff_members.each do |staff|
        tie(ties, staff.organization_id, staff.archived_at ? "Former staff" : "Staff", :team, 4)
      end
    end

    safely(:cast) do
      Production.joins(shows: :show_person_role_assignments)
                .where(show_person_role_assignments: { assignable_type: "Person", assignable_id: person.id })
                .distinct.group_by(&:organization_id).each do |org_id, productions|
        tie(ties, org_id, "Cast in #{names(productions.map(&:name))}", :team, 5)
      end
    end

    safely(:contracts) do
      Contractor.where(person_id: person.id).pluck(:organization_id)
                .concat(Contract.joins(:contract_people).where(contract_people: { person_id: person.id }).pluck(:organization_id))
                .each { |org_id| tie(ties, org_id, "Contractor", :team, 6) }
    end

    safely(:instructor) do
      production_ids = CourseInstructor.where(person_id: person.id).pluck(:production_id) +
                       CourseOffering.where(instructor_person_id: person.id).pluck(:production_id)
      Production.where(id: production_ids).pluck(:organization_id)
                .each { |org_id| tie(ties, org_id, "Course instructor", :team, 7) }
    end

    safely(:talent_pools) do
      Production.joins(talent_pools: :talent_pool_memberships)
                .where(talent_pool_memberships: { member_type: "Person", member_id: person.id })
                .pluck(:organization_id)
                .each { |org_id| tie(ties, org_id, "Talent pool", :team, 8) }
    end

    safely(:contacts) do
      person.organization_ids.each { |org_id| tie(ties, org_id, "In Contacts", :team, 9) }
    end

    safely(:groups) do
      person.groups.includes(:organizations).each do |group|
        group.organizations.each { |org| tie(ties, org.id, "In the group #{group.name}", :team, 10) }
      end
    end

    safely(:courses_taken) do
      Production.joins(:course_offerings)
                .where(course_offerings: { id: person.course_registrations.select(:course_offering_id) })
                .pluck(:organization_id)
                .each { |org_id| tie(ties, org_id, "Course student", :audience, 11) }
    end

    safely(:auditions) do
      Production.joins(audition_cycles: :audition_requests)
                .where(audition_requests: { requestable_type: "Person", requestable_id: person.id })
                .pluck(:organization_id)
                .each { |org_id| tie(ties, org_id, "Requested an audition", :audience, 12) }
    end

    safely(:sign_ups) do
      Production.joins(:sign_up_forms)
                .where(sign_up_forms: { id: sign_up_form_ids })
                .pluck(:organization_id)
                .each { |org_id| tie(ties, org_id, "Signed up", :audience, 13) }
    end

    safely(:tickets) do
      ticket_orders.where(status: %w[paid partially_refunded refunded exchanged]).distinct.pluck(:organization_id)
                   .each { |org_id| tie(ties, org_id, "Purchased tickets", :audience, 14) }
    end

    safely(:followers) do
      followers.subscribed.pluck(:organization_id)
               .each { |org_id| tie(ties, org_id, "Follower", :audience, 15) }
    end
  end

  def sign_up_form_ids
    regs = person.sign_up_registrations
    SignUpSlot.where(id: regs.select(:sign_up_slot_id)).pluck(:sign_up_form_id) +
      SignUpFormInstance.where(id: regs.select(:sign_up_form_instance_id)).pluck(:sign_up_form_id)
  end

  def ticket_orders
    scope = TicketOrder.where("LOWER(ticket_orders.buyer_email) IN (?)", emails)
    user ? scope.or(TicketOrder.where(user_id: user.id)) : scope
  end

  def followers
    Follower.where(person_id: person.id).or(Follower.where("LOWER(followers.email) IN (?)", emails))
  end

  # ---- Account ----

  def account_beginning(made)
    invitation = accepted_invitation_at_creation
    return "The account was made on #{made} from #{invitation}." if invitation

    identity = user.user_identities.where(created_at: ..(user.created_at + AT_CREATION)).order(:created_at).first
    return "The account was made on #{made} by signing in with #{identity.provider_name}." if identity

    unless user.claimed?
      return "The account was made on #{made}, and nobody has signed in to it yet."
    end

    if user.created_at >= SIGN_IN_GROUNDWORK
      if user.password_set_at && user.password_set_at <= user.created_at + AT_CREATION
        return "The account was made on #{made} with a password."
      end
      if user.password_set_at.nil? && user.email_verified_at && user.email_verified_at <= user.created_at + AT_CREATION
        return "The account was made on #{made} with an emailed code."
      end
    end

    "The account was made on #{made}."
  end

  def accepted_invitation_at_creation
    window = (user.created_at - AT_CREATION)..(user.created_at + AT_CREATION)
    if (team = TeamInvitation.where("LOWER(email) IN (?)", emails).where(accepted_at: window).includes(:organization).first)
      return "an invitation to the team at #{org_name(team.organization)}"
    end
    if (invite = PersonInvitation.where("LOWER(email) IN (?)", emails).where(accepted_at: window).includes(:organization).first)
      return "an invitation from #{org_name(invite.organization)}"
    end
    if (group = GroupInvitation.where("LOWER(email) IN (?)", emails).where(accepted_at: window).includes(:group).first)
      return "an invitation to the group #{group.group&.name || 'a group'}"
    end
    nil
  end

  # ---- History ----

  def history_sources
    %i[record_events sign_in_events organization_events invitation_events staff_events cast_events
       talent_pool_events contract_events course_events audition_events sign_up_events ticket_events
       follower_events message_events]
  end

  def record_events
    events = [ Event.new(at: person.created_at, text: "The person record was made.") ]
    if person.last_email_changed_at
      events << Event.new(at: person.last_email_changed_at, text: "Changed the person record's email address.")
    end
    return events unless user

    events << Event.new(at: user.created_at, text: "The account was made.")
    events << Event.new(at: user.email_changed_at, text: "Changed the sign-in email address.") if user.email_changed_at
    if user.deletion_requested_at
      events << Event.new(at: user.deletion_requested_at, text: "Requested that the account be deleted.")
    end
    events
  end

  # Sign-ins still in use: an ended sign-in isn't kept. A superadmin's
  # impersonation is left out, since it wasn't this person.
  def sign_in_events
    return [] unless user

    web = user.sessions.where(impersonator_user_id: nil).order(created_at: :desc).limit(PER_SOURCE).map do |session|
      how = session.sign_in_method_words
      Event.new(at: session.created_at, text: "Signed in on #{session.label}#{" #{how}" if how}.")
    end
    app = user.app_sessions.order(created_at: :desc).limit(PER_SOURCE).map do |app_session|
      device = app_session.device_name.presence || DeviceLabel.from_user_agent(app_session.user_agent)
      Event.new(at: app_session.created_at, text: "Signed in to the app on #{device}.")
    end
    ways = user.user_identities.order(created_at: :desc).limit(PER_SOURCE).map do |identity|
      Event.new(at: identity.created_at, text: "Connected #{identity.provider_name} as a way to sign in.")
    end
    passkeys = user.passkeys.order(created_at: :desc).limit(PER_SOURCE).map do |passkey|
      Event.new(at: passkey.created_at, text: "Added a passkey#{" named #{passkey.name}" if passkey.name.present?}.")
    end
    web + app + ways + passkeys
  end

  def organization_events
    return [] unless user

    owned = Organization.where(owner_id: user.id).order(created_at: :desc).limit(PER_SOURCE).to_a
    created = owned.map { |org| Event.new(at: org.created_at, text: "Made the organization #{org_name(org)}.") }
    joined = user.organization_roles.where.not(organization_id: owned.map(&:id))
                 .includes(:organization).order(created_at: :desc).limit(PER_SOURCE).map do |role|
      Event.new(at: role.created_at, text: "Joined the team at #{org_name(role.organization)}.")
    end
    created + joined
  end

  def invitation_events
    TeamInvitation.where("LOWER(email) IN (?)", emails).includes(:organization)
                  .order(created_at: :desc).limit(PER_SOURCE).map do |invite|
      Event.new(at: invite.created_at, text: "#{org_name(invite.organization)} invited this person to its team.")
    end
  end

  def staff_events
    person.organization_staff_members.includes(:organization).order(created_at: :desc).limit(PER_SOURCE).map do |staff|
      Event.new(at: staff.created_at, text: "#{org_name(staff.organization)} added this person to its staff.")
    end
  end

  def cast_events
    person.show_person_role_assignments.includes(:role, show: { production: :organization })
          .order(created_at: :desc).limit(PER_SOURCE).map do |assignment|
      show = assignment.show
      production = show&.production
      role = assignment.role&.name
      text = "#{org_name(production&.organization)} cast this person#{" as #{role}" if role.present?} " \
             "in #{production&.name || 'a show'} on #{show ? date(show.date_and_time) : 'a date since removed'}."
      Event.new(at: assignment.created_at, text: text)
    end
  end

  def talent_pool_events
    person.talent_pool_memberships.includes(talent_pool: { production: :organization })
          .order(created_at: :desc).limit(PER_SOURCE).map do |membership|
      production = membership.talent_pool&.production
      org = production&.organization
      pool = org && org.organization_talent_pool_id == membership.talent_pool_id ? "its talent pool" : "the talent pool for #{production&.name || 'a production'}"
      Event.new(at: membership.created_at, text: "#{org_name(org)} added this person to #{pool}.")
    end
  end

  def contract_events
    ContractPerson.where(person_id: person.id).includes(contract: :organization)
                  .order(created_at: :desc).limit(PER_SOURCE).map do |contract_person|
      Event.new(at: contract_person.created_at,
                text: "#{org_name(contract_person.contract&.organization)} added this person to a contract.")
    end
  end

  def course_events
    person.course_registrations.includes(course_offering: { production: :organization })
          .order(registered_at: :desc).limit(PER_SOURCE).map do |registration|
      offering = registration.course_offering
      Event.new(at: registration.registered_at,
                text: "Registered for #{offering&.title || 'a course'} at #{org_name(offering&.production&.organization)}.")
    end
  end

  def audition_events
    person.audition_requests.includes(audition_cycle: { production: :organization })
          .order(created_at: :desc).limit(PER_SOURCE).map do |request|
      production = request.audition_cycle&.production
      Event.new(at: request.created_at,
                text: "Requested an audition for #{production&.name || 'a production'} at #{org_name(production&.organization)}.")
    end
  end

  def sign_up_events
    person.sign_up_registrations.includes(sign_up_slot: { sign_up_form: { production: :organization } },
                                          sign_up_form_instance: { sign_up_form: { production: :organization } })
          .order(created_at: :desc).limit(PER_SOURCE).map do |registration|
      form = registration.sign_up_slot&.sign_up_form || registration.sign_up_form_instance&.sign_up_form
      Event.new(at: registration.registered_at || registration.created_at,
                text: "Signed up on #{form&.name || 'a sign-up form'} at #{org_name(form&.production&.organization)}.")
    end
  end

  def ticket_events
    ticket_orders.where.not(paid_at: nil).includes(:organization, ticket_listing: { show: :production })
                 .order(paid_at: :desc).limit(PER_SOURCE).map do |order|
      show = order.ticket_listing&.show
      what = show ? "#{show.production&.name || 'a show'} on #{date(show.date_and_time)}" : "a show"
      Event.new(at: order.paid_at, text: "Purchased tickets to #{what} from #{org_name(order.organization)}.")
    end
  end

  def follower_events
    followers.includes(:organization).order(created_at: :desc).limit(PER_SOURCE).map do |follower|
      Event.new(at: follower.created_at, text: "Became a follower of #{org_name(follower.organization)}.")
    end
  end

  def message_events
    senders = [ person, user ].compact
    Message.where(sender: senders, deleted_at: nil).where.not(system_generated: true)
           .includes(:organization).order(created_at: :desc).limit(PER_SOURCE).map do |message|
      # The organization is where the message lives, not who it went to.
      what = message.subject.present? ? "the message “#{message.subject}”" : "a message"
      where = message.organization ? " in #{org_name(message.organization)}" : ""
      Event.new(at: message.created_at, text: "Sent #{what}#{where}.")
    end
  end
end
