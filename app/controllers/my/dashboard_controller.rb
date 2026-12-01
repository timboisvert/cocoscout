# frozen_string_literal: true

module My
  class DashboardController < ApplicationController
    def index
      # Someone already signed in when their organization was made opens it
      # from here, once (ContractLanding).
      if (first_visit = first_visit_path_for(Current.user) || contract_to_place_path_for(Current.user))
        return redirect_to(first_visit)
      end

      # Get all active profiles and their IDs
      @people = Current.user.people.active.order(:created_at).to_a
      @all_profiles = @people # alias for backward compatibility with view
      @person = Current.user.person # primary person for vacancy links
      people_ids = @people.map(&:id)
      people_by_id = @people.index_by(&:id)

      # Get groups from ALL profiles
      @groups = Group.active.joins(:group_memberships).where(group_memberships: { person_id: people_ids }).distinct.order(:name).to_a
      group_ids = @groups.map(&:id)
      groups_by_id = @groups.index_by(&:id)

      # Get productions where user is in the talent pool (own or shared)
      own_pool_production_ids = Production.joins(talent_pools: :people).where(people: { id: people_ids }).pluck(:id)
      shared_pool_production_ids = Production.joins(talent_pool_shares: { talent_pool: :people }).where(people: { id: people_ids }).pluck(:id)
      @productions = Production.where(id: (own_pool_production_ids + shared_pool_production_ids).uniq)

      # === Calendar data ===
      # Determine month to display
      @current_month = params[:month] ? Date.parse(params[:month]).in_time_zone.beginning_of_month : Time.current.beginning_of_month
      cal_start = 6.months.ago.beginning_of_month
      cal_end = 12.months.from_now.end_of_month
      real_current_month = Time.current.beginning_of_month

      # In the final stretch of a month, a single-month grid hides the weekend
      # that spills into next month. Fold this month and the next into one view
      # (starting at the current week); the forward arrow skips the folded
      # month and stepping back from there returns here. Mirrors the manage
      # home calendar.
      days_left_in_month = (Time.current.end_of_month.to_date - Date.current).to_i
      tail_of_month = days_left_in_month < 7
      @calendar_combined = tail_of_month && @current_month == real_current_month

      if tail_of_month && @current_month == real_current_month
        @prev_month = @current_month - 1.month
        @next_month = real_current_month + 2.months          # skip the folded next month
      elsif tail_of_month && @current_month == real_current_month + 2.months
        @prev_month = real_current_month                     # back to the combined this/next view
        @next_month = @current_month + 1.month
      else
        @prev_month = @current_month - 1.month
        @next_month = @current_month + 1.month
      end
      @can_go_prev = @prev_month >= Time.current.beginning_of_month
      @can_go_next = @next_month <= cal_end

      # The last month rendered in the grid — two months when combined.
      @calendar_last_month = @calendar_combined ? (real_current_month + 1.month) : @current_month

      # Nav-arrow labels: an arrow pointing at the combined view names both months.
      combined_short = "#{real_current_month.strftime('%b')} / #{(real_current_month + 1.month).strftime('%b')}"
      @prev_month_label = (tail_of_month && @prev_month == real_current_month) ? combined_short : @prev_month.strftime("%b")
      @next_month_label = (tail_of_month && @next_month == real_current_month) ? combined_short : @next_month.strftime("%b")

      # Heading: "August / September 2026" when combined, else "August 2026".
      @calendar_heading =
        if @calendar_combined
          if @current_month.year == @calendar_last_month.year
            "#{@current_month.strftime('%B')} / #{@calendar_last_month.strftime('%B %Y')}"
          else
            "#{@current_month.strftime('%B %Y')} / #{@calendar_last_month.strftime('%B %Y')}"
          end
        else
          @current_month.strftime("%B %Y")
        end

      # === Filter parameters ===
      all_calendar_types = %w[show rehearsal meeting course audition shift mic]
      @event_type_filter = params[:event_type].present? ? params[:event_type].split(",") : all_calendar_types
      default_entities = @people.map { |p| "person_#{p.id}" } + @groups.map { |g| "group_#{g.id}" }
      @entity_filter = params[:entity].present? ? params[:entity].split(",") : default_entities
      @calendar_scope = params[:scope].presence || "my_assignments"

      selected_person_ids = @people.select { |p| @entity_filter.include?("person_#{p.id}") }.map(&:id)
      selected_group_ids = @groups.select { |g| @entity_filter.include?("group_#{g.id}") }.map(&:id)

      # Unified calendar events: array of hashes with { date:, time:, title:, subtitle:, path:, type:, color: }
      @calendar_events = []

      # Map show event_types to calendar categories
      show_event_types = []
      show_event_types += %w[show class workshop open_mic] if @event_type_filter.include?("show")
      show_event_types += %w[rehearsal] if @event_type_filter.include?("rehearsal")
      show_event_types += %w[meeting] if @event_type_filter.include?("meeting")

      # --- Shows (from talent pools, both own and shared) ---
      show_data_by_id = {}

      if @calendar_scope == "all_shows"
        # Load ALL shows from productions the user is in (via talent pools)
        if show_event_types.any?
          production_ids = @productions.pluck(:id)
          all_shows = Show
            .where(production_id: production_ids)
            .where("date_and_time >= ? AND date_and_time <= ?", cal_start, cal_end)
            .where(canceled: false)
            .where.not(productions: { production_type: "course" })
            .where(event_type: show_event_types)
            .joins(:production)
            .includes(:production, :location, show_person_role_assignments: :role)
            .distinct.to_a

          # Pre-fetch IDs of shows user is signed up for
          signup_show_ids = if selected_person_ids.any?
            Show.joins(sign_up_form_instances: { sign_up_slots: :sign_up_registrations })
              .where(sign_up_registrations: { person_id: selected_person_ids, status: "confirmed" })
              .where(id: all_shows.map(&:id))
              .pluck(:id).to_set
          else
            Set.new
          end

          all_shows.each do |show|
            show_data_by_id[show.id] = show

            # Check if user has a direct role assignment on this show
            person_assignment = show.show_person_role_assignments
              .detect { |a| a.assignable_type == "Person" && selected_person_ids.include?(a.assignable_id) }
            group_assignment = person_assignment.nil? ? show.show_person_role_assignments
              .detect { |a| a.assignable_type == "Group" && selected_group_ids.include?(a.assignable_id) } : nil
            assignment = person_assignment || group_assignment
            has_signup = signup_show_ids.include?(show.id)

            if assignment || has_signup
              role_name = my_roles_label(show, "Person", selected_person_ids) ||
                          my_roles_label(show, "Group", selected_group_ids)
              color = case show.event_type
              when "rehearsal" then "blue"
              when "meeting" then "green"
              else "pink"
              end
              @calendar_events << {
                date: show.date_and_time.to_date,
                time: show.date_and_time,
                title: show.production.name,
                subtitle: role_name || (has_signup ? "Signed Up" : show.event_type.titleize),
                path: my_show_path(show),
                type: :show,
                color: color,
                event_type: show.event_type
              }
            else
              @calendar_events << {
                date: show.date_and_time.to_date,
                time: show.date_and_time,
                title: show.name_subtitle.presence || show.production.name,
                subtitle: show.date_and_time.strftime("%-I:%M%p").downcase,
                path: my_show_path(show),
                type: :show,
                color: "gray",
                event_type: show.event_type
              }
            end
          end
        end
      else
      if show_event_types.any? && selected_person_ids.any?
        # Shows where the person has a direct role assignment
        person_assigned_shows = Show
          .joins(:show_person_role_assignments)
          .where(show_person_role_assignments: { assignable_type: "Person", assignable_id: selected_person_ids })
          .where("shows.date_and_time >= ? AND shows.date_and_time <= ?", cal_start, cal_end)
          .where.not(productions: { production_type: "course" })
          .where(shows: { event_type: show_event_types })
          .joins(:production)
          .includes(:production, :location, show_person_role_assignments: :role)
          .distinct.to_a

        # Shows where the person has a confirmed sign-up registration
        person_signup_shows = Show
          .joins(sign_up_form_instances: { sign_up_slots: :sign_up_registrations })
          .where(sign_up_registrations: { person_id: selected_person_ids, status: "confirmed" })
          .where("shows.date_and_time >= ? AND shows.date_and_time <= ?", cal_start, cal_end)
          .where.not(productions: { production_type: "course" })
          .where(shows: { event_type: show_event_types })
          .joins(:production)
          .includes(:production, :location, show_person_role_assignments: :role)
          .distinct.to_a

        signup_show_ids_my = person_signup_shows.map(&:id).to_set

        (person_assigned_shows + person_signup_shows).uniq(&:id).each do |show|
          show_data_by_id[show.id] = show
          role_name = my_roles_label(show, "Person", selected_person_ids)

          color = case show.event_type
          when "rehearsal" then "blue"
          when "meeting" then "green"
          else "pink"
          end

          @calendar_events << {
            date: show.date_and_time.to_date,
            time: show.date_and_time,
            title: show.production.name,
            subtitle: role_name || (signup_show_ids_my.include?(show.id) ? "Signed Up" : show.event_type.titleize),
            path: my_show_path(show),
            type: :show,
            color: show.canceled? ? "canceled" : color,
            event_type: show.event_type,
            canceled: show.canceled?
          }
        end
      end

      # Group shows (direct role assignments only)
      if show_event_types.any? && selected_group_ids.any?
        group_assigned_shows = Show
          .joins(:show_person_role_assignments)
          .where(show_person_role_assignments: { assignable_type: "Group", assignable_id: selected_group_ids })
          .where("shows.date_and_time >= ? AND shows.date_and_time <= ?", cal_start, cal_end)
          .where.not(productions: { production_type: "course" })
          .where(shows: { event_type: show_event_types })
          .joins(:production)
          .includes(:production, :location, show_person_role_assignments: :role)
          .distinct.to_a

        group_assigned_shows.each do |show|
          next if show_data_by_id[show.id] # Already added from person shows

          role_name = my_roles_label(show, "Group", selected_group_ids)

          color = case show.event_type
          when "rehearsal" then "blue"
          when "meeting" then "green"
          else "pink"
          end

          @calendar_events << {
            date: show.date_and_time.to_date,
            time: show.date_and_time,
            title: show.production.name,
            subtitle: role_name || show.event_type.titleize,
            path: my_show_path(show),
            type: :show,
            color: show.canceled? ? "canceled" : color,
            event_type: show.event_type,
            canceled: show.canceled?
          }
        end
      end
      end # end of my_assignments scope

      # --- Course sessions ---
      if @event_type_filter.include?("course") && selected_person_ids.any?
        # Courses where user is a registered student
        course_registrations = CourseRegistration
          .confirmed
          .where(person_id: selected_person_ids)
          .includes(course_offering: { production: :shows })
          .to_a

        registered_offering_ids = course_registrations.map(&:course_offering_id).to_set

        course_registrations.each do |reg|
          offering = reg.course_offering
          offering.sessions.each do |session|
            next unless session.date_and_time >= cal_start && session.date_and_time <= cal_end
            @calendar_events << {
              date: session.date_and_time.to_date,
              time: session.date_and_time,
              title: offering.title,
              subtitle: "Course Session",
              path: my_course_path(offering),
              type: :course,
              color: "purple"
            }
          end
        end

        # Courses where user is an instructor (not already included via registration)
        instructor_offerings = CourseOffering
          .joins(:course_offering_instructors)
          .where(course_offering_instructors: { person_id: selected_person_ids })
          .where.not(id: registered_offering_ids.to_a)
          .includes(production: :shows)
          .to_a

        instructor_offerings.each do |offering|
          offering.sessions.each do |session|
            next unless session.date_and_time >= cal_start && session.date_and_time <= cal_end
            @calendar_events << {
              date: session.date_and_time.to_date,
              time: session.date_and_time,
              title: offering.title,
              subtitle: "Instructor",
              path: my_course_path(offering),
              type: :course,
              color: "purple"
            }
          end
        end
      end

      # --- Audition sessions ---
      if @event_type_filter.include?("audition")
        selected_people = @people.select { |p| selected_person_ids.include?(p.id) }
        selected_groups = @groups.select { |g| selected_group_ids.include?(g.id) }
        auditionable_conditions = selected_people.map { |p| [ p.class.name, p.id ] }
        selected_groups.each { |g| auditionable_conditions << [ g.class.name, g.id ] }
      else
        auditionable_conditions = []
      end

      if auditionable_conditions.any?
        all_auditions = Audition
          .joins(:audition_session)
          .joins(audition_request: :audition_cycle)
          .where(audition_cycles: { finalize_audition_invitations: true })
          .where("audition_sessions.start_at >= ? AND audition_sessions.start_at <= ?", cal_start, cal_end)
          .where(
            auditionable_conditions.map { "(auditionable_type = ? AND auditionable_id = ?)" }.join(" OR "),
            *auditionable_conditions.flatten
          )
          .includes(audition_session: :production)
          .to_a

        all_auditions.each do |audition|
          session = audition.audition_session
          @calendar_events << {
            date: session.start_at.to_date,
            time: session.start_at,
            title: session.production.name,
            subtitle: "Audition",
            path: my_auditions_path,
            type: :audition,
            color: "amber"
          }
        end
      end

      # --- House staffing shifts (Staffing module) ---
      # Drafts are hidden: only show a shift once its org has finalized that
      # week's schedule (same gate as the My Shifts page).
      if @event_type_filter.include?("shift") && selected_person_ids.any?
        finalized_weeks = StaffingFinalization.finalized.pluck(:organization_id, :week_start).to_set
        ShiftAssignment
          .where(person_id: selected_person_ids)
          .joins(:shift)
          .where("shifts.starts_at >= ? AND shifts.starts_at <= ?", cal_start, cal_end)
          .includes(shift: [ :house_role, :additional_roles, :organization ])
          .each do |a|
            next unless a.active?

            shift = a.shift
            next unless finalized_weeks.include?([ shift.organization_id, shift.starts_at.to_date.beginning_of_week ])

            @calendar_events << {
              date: shift.starts_at.to_date,
              time: shift.starts_at,
              title: shift.organization&.name || "Shift",
              subtitle: shift.role_label,
              path: my_shifts_path,
              type: :shift,
              color: "teal"
            }
          end
      end

      # Group events by date for the calendar grid
      # --- Favorited open mics (from /mics finder) ---
      # Each favorite injects its next ~12 occurrences as calendar events.
      # Clicking goes to the public mic detail page, not to anything in /my.
      if @event_type_filter.include?("mic")
        favorite_mics = Mic.joins(:mic_favorites)
                           .where(mic_favorites: { user_id: Current.user.id })
                           .includes(:venue).distinct
        favorite_mics.each do |mic|
          mic.next_occurrences(limit: 12).each do |occ|
            starts = occ[:starts_at]
            @calendar_events << {
              date: starts.to_date,
              time: starts,
              title: mic.name,
              subtitle: "Open mic · #{mic.venue.neighborhood_city}",
              path: "/mics/m/#{mic.slug}",
              type: :mic_favorite,
              color: "pink",
              event_type: "open_mic"
            }
          end
        end
      end

      @events_by_date = @calendar_events.group_by { |e| e[:date] }

      # Group events by month for month navigation
      @events_by_month = @calendar_events.group_by { |e| e[:date].beginning_of_month }

      # Get events for the displayed range (two months when combined)
      month_start_date = @current_month.to_date
      month_end_date = (@calendar_last_month || @current_month).end_of_month.to_date
      @month_events = @calendar_events
        .select { |e| e[:date] >= month_start_date && e[:date] <= month_end_date }
        .sort_by { |e| e[:time] }

      # === Alert sections (kept from original dashboard) ===

      # Unresolved vacancy invitations
      @pending_vacancy_invitations = RoleVacancyInvitation
        .unresolved
        .where(person_id: people_ids)
        .includes(role_vacancy: [ :role, { show: :production } ])
        .order("shows.date_and_time ASC")

      # Shifts they've been asked to cover, still open.
      @pending_shift_invitations = ShiftVacancyInvitation.unresolved.joins(shift_vacancy: :shift)
        .where(person_id: people_ids)
        .includes(shift_vacancy: { shift: [ :house_role, :organization ] })
        .order("shifts.starts_at ASC")
        .to_a

      # Contracts the org has signed and sent, waiting on this person's signature.
      @contracts_awaiting_signature = Contract.awaiting_signature_of(people_ids)
        .includes(:organization)
        .order(:created_at)
        .to_a

      # Contract payments they owe that are already due — rent for a night
      # that's happened, an invoice past its date. One dashboard bar per
      # contract; the money still ahead of its due date stays on My Contracts.
      @overdue_contract_payments = ContractPayment
        .status_pending
        .where("due_date < ?", Date.current)
        .joins(contract: :contractor)
        .where(contracts: { status: "active" }, contractors: { person_id: people_ids })
        .includes(contract: [ :organization, :production ])
        .order(:due_date)
        .to_a
        .select(&:collectable_online?)
        .group_by(&:contract)

      # Pending agreement signatures
      @pending_agreements = @productions
        .select(&:agreement_required?)
        .reject { |production| production.agreement_signed_by?(@person) }
        .sort_by(&:name)

      # Staff positions this user still needs to finish onboarding for. Per org —
      # someone can be staff at several organizations, each with its own
      # onboarding to complete. Completion is computed live (accepted + bank).
      @incomplete_staff_onboardings = OrganizationStaffMember.active
        .where(person_id: people_ids)
        .includes(:person, :w9_submissions, organization: :tax_setting)
        .reject(&:onboarding_completed?)
        .sort_by { |m| m.organization.name.to_s.downcase }

      # Staff who owe a signature on their org's (now-)required staff agreement.
      @pending_staff_agreements = OrganizationStaffMember.pending_agreement_signatures(people_ids)

      # Staff who still owe their org a W-9 (people mid-onboarding get it there).
      @pending_w9s = OrganizationStaffMember.pending_w9s(people_ids).select(&:acknowledged?)

      # One-shot greeting after joining an org via its public /join link.
      if flash[:just_joined_organization_id]
        @just_joined_organization = Organization.find_by(id: flash[:just_joined_organization_id])
      end
    end

    private

    # Everything the member holds on a show, compacted for a calendar line:
    # "Magician", "Magician x 2", "Magician x 2, MC". Roles read in lineup
    # order; breaks never count. Nil when they hold nothing.
    def my_roles_label(show, assignable_type, ids)
      names = show.show_person_role_assignments
                  .select { |a| a.assignable_type == assignable_type && ids.include?(a.assignable_id) }
                  .sort_by { |a| a.role&.position || 0 }
                  .filter_map { |a| a.role&.name unless a.role.nil? || a.role.break? }
      return nil if names.empty?

      names.tally.map { |name, count| count > 1 ? "#{name} x #{count}" : name }.join(", ")
    end
  end
end
