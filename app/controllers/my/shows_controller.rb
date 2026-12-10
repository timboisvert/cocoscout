# frozen_string_literal: true

module My
  class ShowsController < ApplicationController
    rescue_from ActiveRecord::RecordNotFound, with: :show_not_found

    def index
      @person = Current.user.person
      @people = Current.user.people.active.order(:created_at).to_a
      people_ids = @people.map(&:id)
      people_by_id = @people.index_by(&:id)

      # Get groups from all profiles
      @groups = Group.active
                     .joins(:group_memberships)
                     .where(group_memberships: { person_id: people_ids })
                     .distinct
                     .order(:name)
                     .to_a
      group_ids = @groups.map(&:id)
      groups_by_id = @groups.index_by(&:id)

      # Two filters (Tim, 2026-10-18): what to list (My Assignments, or every
      # show of the productions they're in) and when (Upcoming, or Past: the
      # dates that have happened, newest first). My Assignments, Upcoming by
      # default.
      @filter = params[:filter].presence_in(%w[my_assignments all]) || "my_assignments"
      @when = params[:when] == "past" ? "past" : "upcoming"
      past = @when == "past"
      range = past ? Show.where("shows.date_and_time < ?", Time.current) : Show.where("shows.date_and_time >= ?", Time.current)
      @event_type_filter = params[:event_type].present? ? params[:event_type].split(",") : EventTypes.all
      default_entities = @people.map { |p| "person_#{p.id}" } + @groups.map { |g| "group_#{g.id}" }
      @entity_filter = params[:entity].present? ? params[:entity].split(",") : default_entities

      selected_person_ids = @people.select { |p| @entity_filter.include?("person_#{p.id}") }.map(&:id)
      selected_group_ids = @groups.select { |g| @entity_filter.include?("group_#{g.id}") }.map(&:id)

      # Step 1: Get ALL shows from talent pool membership (base set for All Shows / By Production)
      # Must check both own pools AND shared pools via talent_pool_shares
      all_talent_pool_show_ids = Set.new

      if selected_person_ids.any?
        # Shows where person is in production's own talent pool
        tp_person_shows = Show.joins(production: { talent_pools: :people })
                              .where(people: { id: selected_person_ids })
                              .merge(range)
                              .where.not(productions: { production_type: "course" })
                              .pluck(:id)
        all_talent_pool_show_ids.merge(tp_person_shows)

        # Shows where person is in a shared talent pool (via talent_pool_shares)
        shared_person_shows = Show.joins(production: { talent_pool_shares: { talent_pool: :people } })
                                  .where(people: { id: selected_person_ids })
                                  .merge(range)
                                  .where.not(productions: { production_type: "course" })
                                  .pluck(:id)
        all_talent_pool_show_ids.merge(shared_person_shows)
      end

      if selected_group_ids.any?
        # Shows where group is in production's own talent pool
        tp_group_shows = Show.joins(production: { talent_pools: :groups })
                             .where(groups: { id: selected_group_ids })
                             .merge(range)
                             .where.not(productions: { production_type: "course" })
                             .pluck(:id)
        all_talent_pool_show_ids.merge(tp_group_shows)

        # Shows where group is in a shared talent pool (via talent_pool_shares)
        shared_group_shows = Show.joins(production: { talent_pool_shares: { talent_pool: :groups } })
                                 .where(groups: { id: selected_group_ids })
                                 .merge(range)
                                 .where.not(productions: { production_type: "course" })
                                 .pluck(:id)
        all_talent_pool_show_ids.merge(shared_group_shows)
      end

      # Step 1b: Get shows where user has sign-up registrations (exclude archived forms)
      sign_up_show_ids = Set.new
      @sign_up_registrations_by_show = Hash.new { |h, k| h[k] = [] }

      if selected_person_ids.any?
        # Get active registrations for the selected people
        registrations = SignUpRegistration
          .where(person_id: selected_person_ids)
          .where.not(status: "cancelled")
          .includes(
            :person,
            sign_up_slot: { sign_up_form_instance: :show, sign_up_form: {} },
            sign_up_form_instance: :show
          )
          .to_a

        registrations.each do |reg|
          # Skip if the sign-up form is archived
          form = reg.sign_up_slot&.sign_up_form
          next if form&.archived_at.present?

          # Get the show from either the slot's instance or the direct instance (queued)
          show = reg.sign_up_slot&.sign_up_form_instance&.show || reg.sign_up_form_instance&.show
          next unless show && (past ? show.date_and_time < Time.current : show.date_and_time >= Time.current)

          sign_up_show_ids << show.id
          @sign_up_registrations_by_show[show.id] << reg
        end
      end

      # Merge sign-up shows into the main set
      all_talent_pool_show_ids.merge(sign_up_show_ids)

      # Step 1c: Shows where the person or group is directly cast (a role
      # assignment) even without talent-pool membership — a one-off casting still
      # belongs here, the same way the homepage calendar shows it.
      if selected_person_ids.any?
        person_assigned_show_ids = Show.joins(:show_person_role_assignments, :production)
                                       .where(show_person_role_assignments: { assignable_type: "Person", assignable_id: selected_person_ids })
                                       .merge(range)
                                       .where.not(productions: { production_type: "course" })
                                       .pluck(:id)
        all_talent_pool_show_ids.merge(person_assigned_show_ids)
      end

      if selected_group_ids.any?
        group_assigned_show_ids = Show.joins(:show_person_role_assignments, :production)
                                      .where(show_person_role_assignments: { assignable_type: "Group", assignable_id: selected_group_ids })
                                      .merge(range)
                                      .where.not(productions: { production_type: "course" })
                                      .pluck(:id)
        all_talent_pool_show_ids.merge(group_assigned_show_ids)
      end

      # Step 1d: the dates under a live contract one of the selected people is
      # on, as the contractor's person or a contract person
      # (docs/contract_people_plan.md): theirs by contract, not by casting.
      # A contract that lives in an organization they can open has its
      # dates there, in production mode, not here (Tim, 2026-11-30:
      # "Nothing of the contract stays on My").
      @contract_show_ids = Set.new
      off_my = ContractLanding.contract_ids_off_my(Current.user)
      if selected_person_ids.any?
        Contract.for_people(selected_person_ids).where.not(status: %w[draft cancelled]).where.not(id: off_my).find_each do |contract|
          @contract_show_ids.merge(contract.contract_shows.merge(range).pluck(:id))
        end
        all_talent_pool_show_ids.merge(@contract_show_ids)
      end

      # Load all shows from talent pool with includes
      all_shows = Show.where(id: all_talent_pool_show_ids)
                      .includes(:production, :location, :event_linkage)
                      .order(:date_and_time)
                      .to_a

      # Filter by event type
      all_shows.select! { |show| @event_type_filter.include?(show.event_type) }

      # One date, shown once (LinkedDates): when a contract's date is followed
      # by a date in the contractor's own production that's in this list too,
      # their own date stands for both and carries the contract's mark.
      followed = all_shows.select { |show| show.linked_show_id && @contract_show_ids.include?(show.linked_show_id) }
      if followed.any?
        stood_for = followed.map(&:linked_show_id).to_set
        all_shows.reject! { |show| stood_for.include?(show.id) }
        @contract_show_ids.merge(followed.map(&:id))
      end

      # Step 2: Get all assignments for these shows (for selected people and groups)
      show_ids = all_shows.map(&:id)
      assignments = if show_ids.any?
        ShowPersonRoleAssignment
          .visible_to_performers
          .where(show_id: show_ids)
          .where(
            "(assignable_type = 'Person' AND assignable_id IN (?)) OR (assignable_type = 'Group' AND assignable_id IN (?))",
            selected_person_ids.presence || [ 0 ],
            selected_group_ids.presence || [ 0 ]
          )
          .includes(:role)
          .to_a
      else
        []
      end

      # Build assignments hash by show_id
      assignments_by_show = Hash.new { |h, k| h[k] = [] }
      assignments.each do |assignment|
        if assignment.assignable_type == "Person"
          person = people_by_id[assignment.assignable_id]
          assignments_by_show[assignment.show_id] << { type: "person", entity: person, assignment: assignment } if person
        elsif assignment.assignable_type == "Group"
          group = groups_by_id[assignment.assignable_id]
          assignments_by_show[assignment.show_id] << { type: "group", entity: group, assignment: assignment } if group
        end
      end

      # Step 3: Build show_data based on filter
      show_data_by_id = {}

      if @filter == "my_assignments"
        # Only include shows where the user has an assignment, a sign-up
        # registration, or a contract
        all_shows.each do |show|
          show_assignments = assignments_by_show[show.id]
          show_sign_ups = @sign_up_registrations_by_show[show.id]
          next if show_assignments.empty? && show_sign_ups.empty? && !@contract_show_ids.include?(show.id)
          show_data_by_id[show.id] = {
            show: show,
            assignments: show_assignments,
            sign_up_registrations: show_sign_ups,
            contract: @contract_show_ids.include?(show.id)
          }
        end
      else
        # "all": every show of the productions they're in, with their assignments (if any)
        all_shows.each do |show|
          show_data_by_id[show.id] = {
            show: show,
            assignments: assignments_by_show[show.id],
            sign_up_registrations: @sign_up_registrations_by_show[show.id],
            contract: @contract_show_ids.include?(show.id)
          }
        end
      end

      # Check if user has ANY shows at all (before filtering) for showing filter bar
      @has_any_shows = all_talent_pool_show_ids.any?

      # Build @shows array
      @shows = show_data_by_id.values.map { |data| data[:show] }.sort_by(&:date_and_time)

      # Get productions from shows
      production_ids = @shows.map(&:production_id).uniq
      @productions = Production.where(id: production_ids).order(:name)

      # Build @show_assignments for compatibility
      @show_assignments = {}
      show_data_by_id.each do |show_id, data|
        @show_assignments[show_id] = data[:assignments]
      end

      # Build show entity rows for the view
      @show_entity_rows = show_data_by_id.values.sort_by { |row| row[:show].date_and_time }

      # Load vacancies created by the user (they said they can't make it)
      # For non-linked shows, the person was removed from cast but we still want to show them
      upcoming_show_ids = @shows.map(&:id)

      @my_vacancies_by_show = {}
      open_vacancies = RoleVacancy
        .where(vacated_by_type: "Person", vacated_by_id: people_ids)
        .where.not(status: [ :filled, :cancelled ])
        .includes(:show, :affected_shows, :role, :invitations)
        .to_a

      open_vacancies.each do |vacancy|
        # For non-linked shows, use the primary show_id
        # For linked shows, use affected_shows if present, otherwise fall back to show_id
        if vacancy.show.linked? && vacancy.affected_shows.any?
          vacancy.affected_shows.each do |affected_show|
            next unless upcoming_show_ids.include?(affected_show.id)
            @my_vacancies_by_show[affected_show.id] ||= []
            @my_vacancies_by_show[affected_show.id] << vacancy
          end
        else
          # Non-linked show, or linked show without affected_shows set
          @my_vacancies_by_show[vacancy.show_id] ||= []
          @my_vacancies_by_show[vacancy.show_id] << vacancy
        end
      end

      # Also include shows where user has an open vacancy but no assignment
      # (for non-linked events where they were removed from cast)
      vacancy_only_show_ids = @my_vacancies_by_show.keys - upcoming_show_ids
      if vacancy_only_show_ids.any? && @filter == "my_assignments"
        vacancy_shows = Show
          .where(id: vacancy_only_show_ids)
          .merge(range)
          .includes(:production, :location, :event_linkage)
          .to_a

        # Filter by event type
        vacancy_shows.select! { |show| @event_type_filter.include?(show.event_type) }

        vacancy_shows.each do |show|
          show_data_by_id[show.id] ||= { show: show, assignments: [], vacancy_only: true }
        end

        # Rebuild shows array and entity rows
        @shows = show_data_by_id.values.map { |data| data[:show] }.sort_by(&:date_and_time)
        @show_entity_rows = show_data_by_id.values.sort_by { |row| row[:show].date_and_time }
      end

      # The pink production filter, as on Manage → Shows & Events (Tim,
      # 2026-10-19): the productions in this view, for anyone with more than
      # one. A production that isn't in the view drops back to all.
      @filter_productions = show_data_by_id.values.map { |data| data[:show].production }.uniq.sort_by { |p| p.name.downcase }
      @production_filter = params[:production].presence&.to_i
      @production_filter = nil unless @filter_productions.any? { |p| p.id == @production_filter }
      if @production_filter
        show_data_by_id.select! { |_, data| data[:show].production_id == @production_filter }
        @shows = show_data_by_id.values.map { |data| data[:show] }.sort_by(&:date_and_time)
        @show_entity_rows = show_data_by_id.values.sort_by { |row| row[:show].date_and_time }
      end

      # Build @show_entities for compatibility
      @show_entities = {}
      @shows.each do |show|
        @show_entities[show.id] = show_data_by_id[show.id]&.[](:assignments) || []
      end

      # Unresolved vacancy invitations for all profiles (not claimed, vacancy still open)
      @pending_vacancy_invitations = RoleVacancyInvitation
                                      .unresolved
                                      .where(person_id: people_ids)
                                      .includes(role_vacancy: [ :role, { show: :production } ])
                                      .order("shows.date_and_time ASC")
    end

    def show
      @person = Current.user.person
      @people = Current.user.people.active.to_a
      people_ids = @people.map(&:id)

      # Get groups from all profiles
      @groups = Group.active
                     .joins(:group_memberships)
                     .where(group_memberships: { person_id: people_ids })
                     .distinct
                     .to_a
      group_ids = @groups.map(&:id)

      # First, find the show
      @show = Show.includes(event_linkage: :shows).find(params[:id])
      @production = @show.production

      # The live contract this date is under that one of their people is on
      # (the contractor's person or a contract person): the date is theirs by
      # contract, and the page reads the deal their way.
      @my_contract = contract_for_date(@show, people_ids)

      # Check access - user can view if they have:
      # 1. Organization manager/viewer role for this production's org
      # 2. Production manager/viewer permission for this production
      # 3. Talent pool membership (own or shared)
      # 4. Direct role assignment on this show
      # 5. Open vacancy for this show
      # 6. Sign-up registration for this show
      # 7. A contract that includes this show
      unless @my_contract || user_can_access_show?(@show, people_ids, group_ids)
        raise ActiveRecord::RecordNotFound
      end

      @show_person_role_assignments = @show.show_person_role_assignments
                                           .visible_to_performers
                                           .includes(:role)
                                           .to_a

      load_ticket_card

      # Preload polymorphic assignables with headshots
      ActiveRecord::Associations::Preloader.new(
        records: @show_person_role_assignments.select { |a| a.assignable_type == "Person" },
        associations: { assignable: { profile_headshots: { image_attachment: :blob } } }
      ).call
      ActiveRecord::Associations::Preloader.new(
        records: @show_person_role_assignments.select { |a| a.assignable_type == "Group" },
        associations: :assignable
      ).call

      # Get my assignments for this show (check all profiles and group assignments)
      @my_assignments = @show_person_role_assignments.select do |a|
        (a.assignable_type == "Person" && people_ids.include?(a.assignable_id)) ||
          (a.assignable_type == "Group" && group_ids.include?(a.assignable_id))
      end

      # Load vacancies for this show created by the user's profiles
      # Used to show "You've indicated you can't make it" indicator
      # Check both primary show and affected_shows (for linked events)
      @my_vacancies = RoleVacancy
        .where(vacated_by_type: "Person", vacated_by_id: people_ids)
        .where.not(status: :filled)
        .where(
          "show_id = :show_id OR EXISTS (SELECT 1 FROM role_vacancy_shows WHERE role_vacancy_shows.role_vacancy_id = role_vacancies.id AND role_vacancy_shows.show_id = :show_id)",
          show_id: @show.id
        )
        .includes(:role)
        .to_a

      # Also include vacancies where a Group vacated (if user is in that group)
      @my_group_vacancies = RoleVacancy
        .where(vacated_by_type: "Group", vacated_by_id: group_ids)
        .where.not(status: :filled)
        .where(
          "show_id = :show_id OR EXISTS (SELECT 1 FROM role_vacancy_shows WHERE role_vacancy_shows.role_vacancy_id = role_vacancies.id AND role_vacancy_shows.show_id = :show_id)",
          show_id: @show.id
        )
        .includes(:role)
        .to_a

      # Build a lookup by [assignable_type, assignable_id] for quick access
      # Note: We don't include role_id because for linked events, each show has different role IDs
      # The vacancy affects ALL roles for that entity on the affected shows
      @vacancies_by_entity = {}
      (@my_vacancies + @my_group_vacancies).each do |vacancy|
        key = [ vacancy.vacated_by_type, vacancy.vacated_by_id ]
        @vacancies_by_entity[key] = vacancy
      end

      # Load sign-up registrations for this show
      @my_sign_up_registrations = SignUpRegistration
        .where(person_id: people_ids)
        .where.not(status: "cancelled")
        .joins("LEFT JOIN sign_up_slots ON sign_up_registrations.sign_up_slot_id = sign_up_slots.id")
        .joins("LEFT JOIN sign_up_form_instances AS slot_instances ON sign_up_slots.sign_up_form_instance_id = slot_instances.id")
        .joins("LEFT JOIN sign_up_form_instances AS direct_instances ON sign_up_registrations.sign_up_form_instance_id = direct_instances.id")
        .where("slot_instances.show_id = :show_id OR direct_instances.show_id = :show_id", show_id: @show.id)
        .includes(:person, sign_up_slot: { sign_up_form_instance: :sign_up_form })
        .to_a

      # My availability for this show, defaulting to current person
      @my_availability = ShowAvailability.find_or_initialize_by(show: @show, available_entity: @person)
    end

    def calendar
      @person = Current.user.person

      # Get groups the person is a member of
      @groups = @person.groups.active.order(:name).to_a
      group_ids = @groups.map(&:id)
      groups_by_id = @groups.index_by(&:id)

      @event_type_filter = params[:event_type] ? params[:event_type].split(",") : EventTypes.all
      @entity_filter = params[:entity] ? params[:entity].split(",") : ([ "person_#{@person.id}" ] + @groups.map { |g| "group_#{g.id}" })

      include_person = @entity_filter.include?("person_#{@person.id}")
      selected_group_ids = @groups.select { |g| @entity_filter.include?("group_#{g.id}") }.map(&:id)

      # Determine date range for loading shows
      # Load from 6 months ago to 12 months in the future to support navigation
      start_date = 6.months.ago.beginning_of_month
      end_date = 12.months.from_now.end_of_month

      # Get all shows from selected entities with entity tracking
      # Must check both own pools AND shared pools via talent_pool_shares
      shows_with_entities = {}

      # Add person shows if selected (both direct and shared talent pools)
      if include_person
        # Person's shows from direct talent pools
        person_shows = Show.joins(production: { talent_pools: :people })
                           .where(people: { id: @person.id })
                           .where("date_and_time >= ? AND date_and_time <= ?", start_date, end_date)
                           .where(canceled: false)
                           .where.not(productions: { production_type: "course" })
                           .includes(:production, :location)
                           .select("shows.*")
                           .distinct
                           .to_a
        person_shows.each do |show|
          shows_with_entities[show.id] ||= { show: show, entities: [] }
          shows_with_entities[show.id][:entities] << "person"
        end

        # Person's shows from shared talent pools
        shared_person_shows = Show.joins(production: { talent_pool_shares: { talent_pool: :people } })
                                  .where(people: { id: @person.id })
                                  .where("date_and_time >= ? AND date_and_time <= ?", start_date, end_date)
                                  .where(canceled: false)
                                  .where.not(productions: { production_type: "course" })
                                  .includes(:production, :location)
                                  .select("shows.*")
                                  .distinct
                                  .to_a
        shared_person_shows.each do |show|
          shows_with_entities[show.id] ||= { show: show, entities: [] }
          shows_with_entities[show.id][:entities] << "person" unless shows_with_entities[show.id][:entities].include?("person")
        end
      end

      # Add group shows in batch if selected (both direct and shared talent pools)
      if selected_group_ids.any?
        # Group shows from direct talent pools
        group_shows = Show.select("shows.*, groups.id as source_group_id")
                          .joins(production: { talent_pools: :groups })
                          .where(groups: { id: selected_group_ids })
                          .where("date_and_time >= ? AND date_and_time <= ?", start_date, end_date)
                          .where(canceled: false)
                          .where.not(productions: { production_type: "course" })
                          .includes(:production, :location)
                          .distinct
                          .to_a
        group_shows.each do |show|
          group_id = show.read_attribute(:source_group_id)
          shows_with_entities[show.id] ||= { show: show, entities: [] }
          shows_with_entities[show.id][:entities] << "group_#{group_id}"
        end

        # Group shows from shared talent pools
        shared_group_shows = Show.select("shows.*, groups.id as source_group_id")
                                 .joins(production: { talent_pool_shares: { talent_pool: :groups } })
                                 .where(groups: { id: selected_group_ids })
                                 .where("date_and_time >= ? AND date_and_time <= ?", start_date, end_date)
                                 .where(canceled: false)
                                 .where.not(productions: { production_type: "course" })
                                 .includes(:production, :location)
                                 .distinct
                                 .to_a
        shared_group_shows.each do |show|
          group_id = show.read_attribute(:source_group_id)
          shows_with_entities[show.id] ||= { show: show, entities: [] }
          entity_key = "group_#{group_id}"
          shows_with_entities[show.id][:entities] << entity_key unless shows_with_entities[show.id][:entities].include?(entity_key)
        end
      end

      # Add shows from sign-up registrations
      @sign_up_registrations_by_show = Hash.new { |h, k| h[k] = [] }
      if include_person
        registrations = SignUpRegistration
          .where(person_id: @person.id)
          .where.not(status: "cancelled")
          .includes(
            :person,
            sign_up_slot: { sign_up_form_instance: :show },
            sign_up_form_instance: :show
          )
          .to_a

        registrations.each do |reg|
          show = reg.sign_up_slot&.sign_up_form_instance&.show || reg.sign_up_form_instance&.show
          next unless show
          next unless show.date_and_time >= start_date && show.date_and_time <= end_date

          shows_with_entities[show.id] ||= { show: show, entities: [] }
          shows_with_entities[show.id][:entities] << "sign_up"
          @sign_up_registrations_by_show[show.id] << reg
        end
      end

      # Extract just the shows and filter by event type
      @shows = shows_with_entities.values.map do |h|
        h[:show]
      end.select { |show| @event_type_filter.include?(show.event_type) }

      # Order shows
      @shows = @shows.sort_by(&:date_and_time)

      # Group shows by month - normalize to Time.zone to ensure consistent hash keys
      @shows_by_month = @shows.group_by { |show| show.date_and_time.in_time_zone.beginning_of_month }

      # Get assignments for these shows - use group_ids instead of pluck
      show_ids = @shows.map(&:id)
      assignments = ShowPersonRoleAssignment.where(show_id: show_ids)
                                            .where("(assignable_type = ? AND assignable_id = ?) OR (assignable_type = ? AND assignable_id IN (?))",
                                                   "Person", @person.id, "Group", group_ids)
                                            .to_a
      @assignments_by_show = assignments.index_by(&:show_id)

      # Build mapping of which entities have assignments for each show
      @show_assignments = {}
      assignments.each do |assignment|
        @show_assignments[assignment.show_id] ||= []
        if assignment.assignable_type == "Person" && assignment.assignable_id == @person.id
          @show_assignments[assignment.show_id] << { type: "person", entity: @person }
        elsif assignment.assignable_type == "Group"
          group = groups_by_id[assignment.assignable_id]
          @show_assignments[assignment.show_id] << { type: "group", entity: group } if group
        end
      end
    end

    def reclaim_vacancy
      @show = Show.find(params[:show_id])
      @vacancy = RoleVacancy.find(params[:vacancy_id])

      # Verify the current user is the one who created the vacancy
      people_ids = Current.user.people.active.pluck(:id)
      group_ids = Group.active
                       .joins(:group_memberships)
                       .where(group_memberships: { person_id: people_ids })
                       .pluck(:id)

      can_reclaim = (@vacancy.vacated_by_type == "Person" && people_ids.include?(@vacancy.vacated_by_id)) ||
                    (@vacancy.vacated_by_type == "Group" && group_ids.include?(@vacancy.vacated_by_id))

      # User can reclaim if they own the vacancy and it's not already filled or cancelled
      # This includes: open, finding_replacement, and not_filling statuses
      is_reclaimable = !@vacancy.filled? && !@vacancy.cancelled?

      unless can_reclaim && is_reclaimable
        redirect_to my_show_path(@show), alert: "You cannot reclaim this vacancy."
        return
      end

      if @vacancy.reclaim!(by: Current.user)
        redirect_to my_show_path(@show), notice: "Great! You're back on the call sheet."
      else
        redirect_to my_show_path(@show), alert: "Unable to reclaim the vacancy."
      end
    end

    # A cast or crew member's private access need for the production
    # (accessibility plan §3), from their date's page. Only someone assigned
    # to the date can save one; only the production team managers see it.
    def access_need
      @show = Show.find(params[:id])
      people_ids = Current.user.people.active.pluck(:id)
      group_ids = GroupMembership.where(person_id: people_ids).pluck(:group_id)
      visible = @show.show_person_role_assignments.visible_to_performers
      assigned = visible.where(assignable_type: "Person", assignable_id: people_ids)
                        .or(visible.where(assignable_type: "Group", assignable_id: group_ids)).exists?
      raise ActiveRecord::RecordNotFound unless assigned && Current.user.person

      saved = AccessNeed.record!(person: Current.user.person, production: @show.production,
                                 needed: params.dig(:access_need, :needed) == "1", note: params.dig(:access_need, :note))
      redirect_to my_show_path(@show), notice: (saved ? "Your access need has been saved. Only the production team managers can see it." : "Your access need has been removed.")
    end

    private

    # The Tickets box (TicketSalesAccess, by Who sees sales): the count and
    # this date's link to share, and nothing more on this page (Tim,
    # 2026-10-17). A production team manager at Everything also gets the
    # comps count and a button to the date's sales page in the Production
    # Dashboard.
    def load_ticket_card
      return load_followed_ticket_card if @show.follows_contract?

      listing = @show.ticket_listing
      @ticket_level = listing && TicketSalesAccess.level_for(Current.user, listing)
      return unless @ticket_level

      @ticket_listing = listing
      @ticket_stats = Ticketing::ListingStats.of(listing)
      @ticket_link = TicketLink.for(@show, listing: listing)
      team_level = TicketSalesAccess.team_level_for(Current.user, @production)
      @ticket_sales_path = if @my_contract || TicketSalesAccess.on_contract_for?(Current.user, listing)
        # Theirs by contract: who's coming, their comps, and afterwards how it
        # sold, are on this show's Tickets page.
        my_show_tickets_path(@show)
      elsif team_level == :full
        manage_production_sale_path(@production, listing)
      end
      # Discount codes to pass along: the team's, or the ones shared with the cast.
      @ticket_codes = TicketDiscountCode.shared_for(listing, cast: team_level.nil? && !TicketSalesAccess.can_see?(Current.user, listing))
    end

    # The contract's own dates first; failing that, the one live contract
    # they're on for this production (a production that has had several
    # contracts counts only its rental-linked dates as a contract's, and an
    # older date may be linked to none).
    # A date that follows another organization's contract date
    # (LinkedDates): the tickets are sold by that organization, and what
    # this viewer sees of them is their own organization's choice, one layer
    # down (LinkedTicketSales): its managers what the contractor sees, its
    # team and cast the count and the link.
    def load_followed_ticket_card
      connection = LinkedTicketSales.connection_for(@show)
      listing = LinkedTicketSales.listing_for(@show, connection: connection)
      @ticket_level = listing && LinkedTicketSales.level_for(Current.user, @show, connection: connection)
      return unless @ticket_level

      @ticket_listing = listing
      @ticket_seller = connection.organization
      @ticket_stats = Ticketing::ListingStats.of(listing)
      @ticket_link = TicketLink.for(listing.show, listing: listing)
      # No button into the sales page from My: that page is their
      # organization's, reached from its production.
      @ticket_sales_path = nil
      @ticket_codes = []
    end

    def contract_for_date(show, people_ids)
      contracts = Contract.for_people(people_ids).where.not(status: %w[draft cancelled]).includes(:contractor, :organization).to_a
      contracts.detect { |contract| contract.contract_shows.exists?(id: show.id) } ||
        contracts.select { |contract| contract.production_id == show.production_id && contract.status_active? }.then { |mine| mine.one? ? mine.first : nil }
    end

    def user_can_access_show?(show, people_ids, group_ids)
      production = show.production

      # 1. Organization manager/viewer role
      org_role = Current.user.organization_roles.find_by(organization_id: production.organization_id)
      return true if org_role&.company_role.in?(%w[manager viewer])

      # 2. Production-specific manager/viewer permission
      prod_permission = Current.user.production_permissions.find_by(production_id: production.id)
      return true if prod_permission&.role.in?(%w[manager viewer])

      # 3. Talent pool membership (person or group)
      effective_pool = production.effective_talent_pool
      if effective_pool
        return true if TalentPoolMembership.where(talent_pool: effective_pool, member_type: "Person", member_id: people_ids).exists?
        return true if group_ids.present? && TalentPoolMembership.where(talent_pool: effective_pool, member_type: "Group", member_id: group_ids).exists?
      end

      # 4. Direct role assignment on this show
      return true if ShowPersonRoleAssignment.where(show: show, assignable_type: "Person", assignable_id: people_ids).exists?
      return true if group_ids.present? && ShowPersonRoleAssignment.where(show: show, assignable_type: "Group", assignable_id: group_ids).exists?

      # 5. Open vacancy for this show
      return true if RoleVacancy.where(show: show, vacated_by_type: "Person", vacated_by_id: people_ids)
                                .where.not(status: %w[filled cancelled]).exists?

      # 6. Sign-up registration for this show
      return true if SignUpRegistration.joins(sign_up_slot: :sign_up_form_instance)
                                       .where(sign_up_form_instances: { show_id: show.id })
                                       .where(person_id: people_ids)
                                       .where.not(status: "cancelled").exists?

      return true if SignUpRegistration.joins(:sign_up_form_instance)
                                       .where(sign_up_form_instances: { show_id: show.id })
                                       .where(person_id: people_ids)
                                       .where.not(status: "cancelled").exists?

      false
    end

    def show_not_found
      redirect_to my_shows_path, alert: "Show not found or you don't have access to it."
    end
  end
end
