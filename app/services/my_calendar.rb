# frozen_string_literal: true

# Every date on one person's calendar: the shows, rehearsals, and meetings
# they're in, the other dates of their productions, the courses they take
# and teach, their auditions, their shifts, and the open mics they saved.
#
# This is the one list. Home draws its calendar from it, and Sync my
# calendar writes the same dates to the person's Google calendar and to
# their private link (Tim, 2026-12-10: "whatever anybody would see in their
# My Dashboard calendar"), so the three can never disagree. It was the body
# of My::DashboardController#index until then.
#
# Each date is a hash. What Home draws: date, time, title, subtitle, path,
# type, color, event_type, canceled. What a calendar outside CocoScout needs
# besides: key (the same date always has the same key), kind (which switch
# on Sync my calendar it answers to), ends, record, and place.
class MyCalendar
  include Rails.application.routes.url_helpers

  TYPES = %w[show rehearsal meeting course audition shift mic].freeze
  SCOPES = %w[my_assignments all_shows].freeze
  # The kinds of show that count as a "show" on the calendar.
  SHOW_KINDS = { "rehearsal" => "rehearsal", "meeting" => "meeting" }.freeze
  COLORS = { "rehearsal" => "blue", "meeting" => "green" }.freeze

  attr_reader :user, :types, :scope, :from, :to

  # entities: the "person_12" and "group_3" keys to include; nil is everyone.
  def initialize(user, types: TYPES, scope: "my_assignments", entities: nil,
                 from: 6.months.ago.beginning_of_month, to: 12.months.from_now.end_of_month)
    @user = user
    @types = types
    @scope = SCOPES.include?(scope) ? scope : "my_assignments"
    @entities = entities
    @from = from
    @to = to
  end

  # Every active profile the person has, oldest first.
  def people = @people ||= user.people.active.order(:created_at).to_a

  # The groups any of those profiles is in.
  def groups
    @groups ||= Group.active.joins(:group_memberships).where(group_memberships: { person_id: people.map(&:id) })
                     .distinct.order(:name).to_a
  end

  # The productions whose talent pool they're in, their own or a shared one.
  def productions
    @productions ||= begin
      ids = people.map(&:id)
      own = Production.joins(talent_pools: :people).where(people: { id: ids }).pluck(:id)
      shared = Production.joins(talent_pool_shares: { talent_pool: :people }).where(people: { id: ids }).pluck(:id)
      Production.where(id: (own + shared).uniq)
    end
  end

  def default_entities = people.map { |p| "person_#{p.id}" } + groups.map { |g| "group_#{g.id}" }
  def entities = @entities || default_entities
  def selected_person_ids = @selected_person_ids ||= people.select { |p| entities.include?("person_#{p.id}") }.map(&:id)
  def selected_group_ids = @selected_group_ids ||= groups.select { |g| entities.include?("group_#{g.id}") }.map(&:id)

  def events
    @events ||= show_events + course_events + audition_events + shift_events + mic_events
  end

  private

  def show_event_types
    kinds = []
    kinds += %w[show class workshop open_mic] if types.include?("show")
    kinds += %w[rehearsal] if types.include?("rehearsal")
    kinds += %w[meeting] if types.include?("meeting")
    kinds
  end

  def show_events
    wanted = show_event_types
    return [] if wanted.empty?

    scope == "all_shows" ? production_show_events(wanted) : my_show_events(wanted)
  end

  # Every date of the productions they're in, theirs in color and the rest
  # in gray.
  def production_show_events(wanted)
    shows = Show
      .where(production_id: productions.pluck(:id))
      .where("date_and_time >= ? AND date_and_time <= ?", from, to)
      .where(canceled: false)
      .where.not(productions: { production_type: "course" })
      .where(event_type: wanted)
      .joins(:production)
      .includes(:production, :location, :location_space, show_person_role_assignments: :role)
      .distinct.to_a

    signed_up = if selected_person_ids.any?
      Show.joins(sign_up_form_instances: { sign_up_slots: :sign_up_registrations })
          .where(sign_up_registrations: { person_id: selected_person_ids, status: "confirmed" })
          .where(id: shows.map(&:id))
          .pluck(:id).to_set
    else
      Set.new
    end

    shows.map do |show|
      mine = show.show_person_role_assignments.any? do |a|
        (a.assignable_type == "Person" && selected_person_ids.include?(a.assignable_id)) ||
          (a.assignable_type == "Group" && selected_group_ids.include?(a.assignable_id))
      end
      has_signup = signed_up.include?(show.id)

      if mine || has_signup
        role_name = roles_label(show, "Person", selected_person_ids) || roles_label(show, "Group", selected_group_ids)
        show_event(show, subtitle: role_name || (has_signup ? "Signed Up" : show.event_type.titleize),
                         color: COLORS.fetch(show.event_type, "pink"), role: role_name)
      else
        show_event(show, title: show.name_subtitle.presence || show.production.name,
                         subtitle: show.date_and_time.strftime("%-I:%M%p").downcase, color: "gray", mine: false)
      end
    end
  end

  # Only the dates they're in: cast, or signed up, themselves or a group.
  def my_show_events(wanted)
    events = []
    seen = Set.new

    if selected_person_ids.any?
      assigned = Show
        .joins(:show_person_role_assignments)
        .where(show_person_role_assignments: { assignable_type: "Person", assignable_id: selected_person_ids })
        .where("shows.date_and_time >= ? AND shows.date_and_time <= ?", from, to)
        .where.not(productions: { production_type: "course" })
        .where(shows: { event_type: wanted })
        .joins(:production)
        .includes(:production, :location, :location_space, show_person_role_assignments: :role)
        .distinct.to_a

      signed_up = Show
        .joins(sign_up_form_instances: { sign_up_slots: :sign_up_registrations })
        .where(sign_up_registrations: { person_id: selected_person_ids, status: "confirmed" })
        .where("shows.date_and_time >= ? AND shows.date_and_time <= ?", from, to)
        .where.not(productions: { production_type: "course" })
        .where(shows: { event_type: wanted })
        .joins(:production)
        .includes(:production, :location, :location_space, show_person_role_assignments: :role)
        .distinct.to_a
      signed_up_ids = signed_up.map(&:id).to_set

      (assigned + signed_up).uniq(&:id).each do |show|
        seen << show.id
        role_name = roles_label(show, "Person", selected_person_ids)
        events << show_event(show, subtitle: role_name || (signed_up_ids.include?(show.id) ? "Signed Up" : show.event_type.titleize),
                                   color: show.canceled? ? "canceled" : COLORS.fetch(show.event_type, "pink"),
                                   role: role_name, canceled: show.canceled?)
      end
    end

    if selected_group_ids.any?
      Show
        .joins(:show_person_role_assignments)
        .where(show_person_role_assignments: { assignable_type: "Group", assignable_id: selected_group_ids })
        .where("shows.date_and_time >= ? AND shows.date_and_time <= ?", from, to)
        .where.not(productions: { production_type: "course" })
        .where(shows: { event_type: wanted })
        .joins(:production)
        .includes(:production, :location, :location_space, show_person_role_assignments: :role)
        .distinct.to_a.each do |show|
          next if seen.include?(show.id)

          role_name = roles_label(show, "Group", selected_group_ids)
          events << show_event(show, subtitle: role_name || show.event_type.titleize,
                                     color: show.canceled? ? "canceled" : COLORS.fetch(show.event_type, "pink"),
                                     role: role_name, canceled: show.canceled?)
        end
    end

    events
  end

  def show_event(show, subtitle:, color:, title: show.production.name, mine: true, role: nil, canceled: nil)
    event = {
      date: show.date_and_time.to_date, time: show.date_and_time, title: title, subtitle: subtitle,
      path: my_show_path(show), type: :show, color: color, event_type: show.event_type,
      key: "show-#{show.id}", kind: mine ? SHOW_KINDS.fetch(show.event_type, "show") : "other",
      ends: show.ends_at, record: show, role: role, mine: mine
    }
    event[:canceled] = canceled unless canceled.nil?
    event
  end

  # Every session of the courses they're registered in, then the sessions
  # they teach in the ones they aren't also taking. Who teaches a session is
  # CourseInstructors' rule: the session's own instructors when it has any
  # (a guest, or someone covering), else its run's.
  def course_events
    return [] unless types.include?("course") && selected_person_ids.any?

    events = []
    registrations = CourseRegistration.confirmed.where(person_id: selected_person_ids)
                                      .includes(course_offering: { production: :shows }).to_a
    registered = registrations.map(&:course_offering_id).to_set
    registrations.each do |registration|
      events.concat(session_events(registration.course_offering, "Course Session", "course_student"))
    end

    run_ids = CourseOfferingInstructor.where(person_id: selected_person_ids).pluck(:course_offering_id) +
              Show.joins(:show_instructors).where(show_instructors: { person_id: selected_person_ids }).where.not(course_offering_id: nil).pluck(:course_offering_id)
    CourseOffering.where(id: run_ids.uniq - registered.to_a).includes(:course_offering_instructors, production: :shows).to_a.each do |offering|
      run_people = offering.course_offering_instructors.map(&:person_id)
      events.concat(session_events(offering, "Instructor", "course_instructor", sessions: offering.sessions.includes(:show_instructors)) do |session|
        own = session.show_instructors.select { |row| selected_person_ids.include?(row.person_id) }
        next ShowInstructor::KINDS.fetch(own.first.kind) if own.any?

        "Instructor" if session.show_instructors.empty? && (run_people & selected_person_ids).any?
      end)
    end
    events
  end

  # With a block, a session is listed only when the block answers with its
  # subtitle (the sessions someone teaches, not every one in the run).
  def session_events(offering, subtitle, kind, sessions: offering.sessions)
    sessions.filter_map do |session|
      next unless session.date_and_time >= from && session.date_and_time <= to

      subtitle = yield(session) if block_given?
      next unless subtitle

      { date: session.date_and_time.to_date, time: session.date_and_time, title: offering.title, subtitle: subtitle,
        path: my_course_path(offering), type: :course, color: "purple",
        key: "course-#{session.id}", kind: kind, ends: session.ends_at, record: session, mine: true }
    end
  end

  # Their auditions, once the invitations are final.
  def audition_events
    return [] unless types.include?("audition")

    who = people.select { |p| selected_person_ids.include?(p.id) }.map { |p| [ p.class.name, p.id ] } +
          groups.select { |g| selected_group_ids.include?(g.id) }.map { |g| [ g.class.name, g.id ] }
    return [] if who.empty?

    Audition
      .joins(:audition_session)
      .joins(audition_request: :audition_cycle)
      .where(audition_cycles: { finalize_audition_invitations: true })
      .where("audition_sessions.start_at >= ? AND audition_sessions.start_at <= ?", from, to)
      .where(who.map { "(auditionable_type = ? AND auditionable_id = ?)" }.join(" OR "), *who.flatten)
      .includes(audition_session: [ :production, :location ])
      .to_a.map do |audition|
        session = audition.audition_session
        { date: session.start_at.to_date, time: session.start_at, title: session.production.name, subtitle: "Audition",
          path: my_auditions_path, type: :audition, color: "amber",
          key: "audition-#{audition.id}", kind: "audition", ends: session.end_at, record: session, mine: true }
      end
  end

  # Their shifts. A draft is hidden: a shift shows once its organization has
  # made that week's schedule final (the same gate as My Shifts).
  def shift_events
    return [] unless types.include?("shift") && selected_person_ids.any?

    finalized_weeks = StaffingFinalization.finalized.pluck(:organization_id, :week_start).to_set
    ShiftAssignment
      .where(person_id: selected_person_ids)
      .joins(:shift)
      .where("shifts.starts_at >= ? AND shifts.starts_at <= ?", from, to)
      .includes(shift: [ :house_role, :additional_roles, :organization ])
      .filter_map do |assignment|
        next unless assignment.active?

        shift = assignment.shift
        next unless finalized_weeks.include?([ shift.organization_id, shift.starts_at.to_date.beginning_of_week ])

        { date: shift.starts_at.to_date, time: shift.starts_at, title: shift.organization&.name || "Shift",
          subtitle: shift.role_label, path: my_shifts_path, type: :shift, color: "teal",
          key: "shift-#{shift.id}", kind: "shift", ends: shift.ends_at, record: shift, mine: true }
      end
  end

  # The open mics they saved on the mics finder: each one's next twelve
  # nights. These open the mic's own public page, nothing in My.
  def mic_events
    return [] unless types.include?("mic")

    Mic.joins(:mic_favorites).where(mic_favorites: { user_id: user.id }).includes(:venue).distinct.flat_map do |mic|
      mic.next_occurrences(limit: 12).map do |occurrence|
        starts = occurrence[:starts_at]
        { date: starts.to_date, time: starts, title: mic.name, subtitle: "Open mic · #{mic.venue.neighborhood_city}",
          path: "/mics/m/#{mic.slug}", type: :mic_favorite, color: "pink", event_type: "open_mic",
          key: "mic-#{mic.id}-#{starts.utc.strftime('%Y%m%d%H%M')}", kind: "mic", ends: nil, record: mic, mine: true }
      end
    end
  end

  # Everything the member holds on a show, compacted for a calendar line:
  # "Magician", "Magician x 2", "Magician x 2, MC". Roles read in lineup
  # order; breaks never count. Nil when they hold nothing.
  def roles_label(show, assignable_type, ids)
    names = show.show_person_role_assignments
                .select { |a| a.assignable_type == assignable_type && ids.include?(a.assignable_id) }
                .sort_by { |a| a.role&.position || 0 }
                .filter_map { |a| a.role&.name unless a.role.nil? || a.role.break? }
    return nil if names.empty?

    names.tally.map { |name, count| count > 1 ? "#{name} x #{count}" : name }.join(", ")
  end
end
