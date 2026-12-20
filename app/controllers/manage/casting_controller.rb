# frozen_string_literal: true

module Manage
  class CastingController < Manage::ManageController
    include CastablePeople
    include TalentPoolAccess

    before_action :set_production, except: [ :org_index ]
    before_action :check_production_access, except: [ :org_index ]
    before_action :check_not_third_party, except: [ :org_index ]
    before_action :set_show,
                  only: %i[show_cast board assign_person_to_role assign_guest_to_role remove_person_from_role replace_assignment move_assignment create_vacancy notify_cast reopen_casting copy_cast_to_linked set_call_time show_choices]
    # Production team viewers look; managers change things (Tim, 2026-10-17).
    before_action :ensure_user_is_manager, except: %i[index org_index show_cast]

    # Casting's front page: every coming date that still wants something
    # under To do, then the dates that are cast and notified
    # (CastingFrontPage). Past dates are one click away.
    def org_index
      @productions = Current.user.accessible_productions.castable.order(:name)
      @production_filter = params[:production].presence
      @filter = params[:filter] == "past" ? "past" : "upcoming"
      shown = @production_filter ? @productions.where(id: @production_filter) : @productions
      @front = CastingFrontPage.new(shown, past: @filter == "past", all: params[:all].present?)
      # What Talent pools lists (TalentPoolAccess#listed_pools), never every
      # production's own pool, empty or not (Tim, 2026-12-19: "124 pools").
      pools, = listed_pools
      @pool_count = pools.size
      @pool_people = TalentPoolMembership.where(talent_pool_id: pools.map(&:id), member_type: "Person").distinct.count(:member_id)
      # A role that is really a shift, offered to the owner and managers (StaffingOffer)
      @staffing_offer = StaffingOffer.new(Current.organization).offers.first if Current.user.superadmin? || Current.organization.manageable_by?(Current.user)
    end

    # A production's casting: where it stands, its whole-run cast when it
    # has one, and its dates as Casting's front page lists them, soonest
    # first. Canceled dates are left out.
    def index
      @filter = params[:filter] || session[:casting_filter] || "upcoming"
      @filter = "upcoming" unless @filter == "past"
      session[:casting_filter] = @filter
      past = @filter == "past"
      @front = CastingFrontPage.new(Production.where(id: @production.id), past: past, all: params[:all].present?)

      # Where casting stands (Not set up, Casting enabled, Off), and the dates
      # this list leaves out because their casting is off: the page says how
      # many, so an empty list never reads as "nothing is scheduled".
      @casting_status = CastingStatus.new(@production)
      time = past ? "date_and_time < ?" : "date_and_time >= ?"
      in_view = @production.shows.where(canceled: [ false, nil ]).where(time, Time.current)
      @dates_in_view = in_view.count
      @casting_off_in_view = in_view.where(casting_enabled: false).count
      @canceled_hidden = @dates_in_view.zero? && @production.shows.where(canceled: true).where(time, Time.current).exists?
    end

    def show_cast
      @linked_shows = @show.linked? ? @show.linked_shows.includes(:show_person_role_assignments).to_a : []

      # The same board three ways: to cast on, to read once the cast is
      # finalized (with "They can't make it" and reopening), and to look at
      # for someone who changes nothing.
      @board = board_mode
      load_board
      @sign_up_registrations = @show.sign_up_registrations.includes(person: { profile_headshots: { image_attachment: :blob } }).to_a

      # The dates either side of this one, for the arrows at the top
      dates = @production.shows.where(casting_enabled: true, canceled: false).where.not(id: @show.id)
      @earlier = dates.where(date_and_time: ...@show.date_and_time).order(date_and_time: :desc).first
      @later = dates.where(date_and_time: @show.date_and_time..).order(:date_and_time).first
    end

    # The board drawn again after its running order was changed on it
    # (role_editor_controller, from Manage::DateOrdersController).
    def board
      render_board(push: false)
    end

    def assign_person_to_role
      # Get the assignable entity (a person) and the role
      if params[:person_id].present?
        assignable = castable_people(@show).find(params[:person_id])
      else
        render json: { error: "Must provide person_id" }, status: :unprocessable_content
        return
      end

      role = resolve_show_role(params[:role_id])
      return if role.nil?

      # Not on the list of who can fill it: pointed out once (force is the yes)
      if !params[:force] && !role.eligible?(assignable)
        render json: { error: "#{assignable.name} is not on the list of who can fill #{role.name}.", not_on_list: true }, status: :unprocessable_content
        return
      end

      # Check if this assignable is already assigned to this role - silently ignore (no-op)
      existing_assignment = @show.show_person_role_assignments.find_by(assignable: assignable, role: role)
      if existing_assignment
        # Already assigned - just return success with current state (no-op)
        # This handles the case where user drags someone who's already in a multi-person role
        return render_board
      end

      # Check if role has available slots
      if role.fully_filled?(@show)
        render json: { error: "This role is already fully cast" }, status: :unprocessable_content
        return
      end

      # Double-booked at an overlapping time, or declared unavailable? Stop and
      # ask (the client shows the conflict modal; "Cast anyway" resubmits with
      # allow_conflicts).
      return if render_conflict_response(assignable)

      # Make the assignment (position is auto-assigned by model callback)
      # Use find_or_create_by to handle race conditions with unique constraint
      begin
        @show.show_person_role_assignments.create!(assignable: assignable, role: role)
      rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
        # Already assigned (race condition or validation) - just return success if it's the uniqueness error
        if e.is_a?(ActiveRecord::RecordNotUnique) || e.message.include?("already assigned")
          return render_board
        end
        raise e
      end

      render_board
    end

    # replacing: the assignment whose spot the guest takes, if any
    def assign_guest_to_role
      guest_name = params[:guest_name].to_s.strip
      guest_email = params[:guest_email].to_s.strip.presence
      return refuse("Guest name is required") if guest_name.blank?

      role = resolve_show_role(params[:role_id])
      return if role.nil?

      # A guest is never on the list of who can fill it
      return refuse("#{guest_name} is not on the list of who can fill #{role.name}.", not_on_list: true) if role.narrowed? && !params[:force]

      replacing = params[:replacing].present? ? @show.show_person_role_assignments.where(role: role).find(params[:replacing]) : nil
      return refuse("This role is already fully cast") if replacing.nil? && role.fully_filled?(@show)

      # An email that is someone's in Contacts casts them, not a guest
      person = guest_email && Current.organization.people.find_by(email: guest_email)
      if person
        return refuse("This person is already assigned to this role") if @show.show_person_role_assignments.exists?(assignable: person, role: role)
        return if render_conflict_response(person)
      end

      ActiveRecord::Base.transaction do
        position = replacing&.position
        replacing&.destroy!
        who = person ? { assignable: person } : { guest_name: guest_name, guest_email: guest_email }
        @show.show_person_role_assignments.create!(role: role, position: position, **who)
      end
      render_board
    end

    def remove_person_from_role
      assignment = @show.show_person_role_assignments.find(params[:assignment_id])
      assignment.destroy!
      render_board(assignable_type: assignment.assignable_type, assignable_id: assignment.assignable_id, person_id: assignment.assignable_id)
    end

    # Put someone else in a spot that is cast, in one step
    def replace_assignment
      assignment = @show.show_person_role_assignments.find(params[:assignment_id])
      return refuse("Must provide new_person_id") if params[:new_person_id].blank?

      person = castable_people(@show).find(params[:new_person_id])
      role = assignment.role
      return render_board if assignment.assignable == person
      return refuse("#{person.name} is already assigned to this role") if @show.show_person_role_assignments.exists?(assignable: person, role: role)
      return refuse("#{person.name} is not on the list of who can fill #{role.name}.", not_on_list: true) if !params[:force] && !role.eligible?(person)
      return if render_conflict_response(person)

      ActiveRecord::Base.transaction do
        position = assignment.position
        assignment.destroy!
        @show.show_person_role_assignments.create!(assignable: person, role: role, position: position)
      end
      render_board
    end

    # Someone cast here goes to another act or role on the same date. If one
    # person has it already, the two trade.
    def move_assignment
      assignment = @show.show_person_role_assignments.find(params[:assignment_id])
      from = assignment.role
      to = resolve_show_role(params[:role_id])
      return if to.nil?
      return render_board if to == from

      there = @show.show_person_role_assignments.where(role: to).to_a
      name = assignment.assignable&.name || assignment.guest_name
      return refuse("#{name} is already cast as #{to.name}.") if assignment.assignable && there.any? { |other| other.assignable == assignment.assignable }

      trading = there.size >= to.total_slots ? there : []
      return refuse("This role is already fully cast") if trading.many? || to.break?

      other = trading.first
      back = @show.show_person_role_assignments.where(role: from).to_a
      return refuse("#{other.assignable.name} is already cast as #{from.name}.") if other&.assignable && back.any? { |one| one.assignable == other.assignable }
      unless params[:force]
        out = [ [ assignment, to ], ([ other, from ] if other) ].compact.find { |who, role| who.assignable ? !role.eligible?(who.assignable) : role.narrowed? }
        return refuse("#{out[0].assignable&.name || out[0].guest_name} is not on the list of who can fill #{out[1].name}.", not_on_list: true) if out
      end

      put = ->(who, role, position) { @show.show_person_role_assignments.create!(role: role, position: position, **(who.assignable ? { assignable: who.assignable } : { guest_name: who.guest_name, guest_email: who.guest_email })) }
      ActiveRecord::Base.transaction do
        [ assignment, other ].compact.each(&:destroy!)
        put.call(assignment, to, other&.position)
        put.call(other, from, assignment.position) if other
      end
      render_board
    end

    # Create a vacancy from an existing role assignment
    # This removes the assignment and creates an open vacancy
    def create_vacancy
      # The show's own lineup: an act-based (or custom-roles) show's roles
      # belong to the show, so @production.roles (show_id IS NULL) misses them.
      role = @show.available_roles.find_by(id: params[:role_id])

      unless role
        respond_to do |format|
          format.html { redirect_to manage_casting_show_cast_path(@production, @show), alert: "This show's lineup has changed. Reload the page and try again." }
          format.json { render_stale_lineup_error }
        end
        return
      end

      # Find the specific assignment by role AND assignable (not just role)
      assignment = if params[:assignable_type].present? && params[:assignable_id].present?
        @show.show_person_role_assignments.find_by(
          role: role,
          assignable_type: params[:assignable_type],
          assignable_id: params[:assignable_id]
        )
      else
        @show.show_person_role_assignments.find_by(role: role)
      end

      unless assignment
        respond_to do |format|
          format.html { redirect_to manage_casting_show_cast_path(@production, @show), alert: "No assignment found for this role." }
          format.json { render json: { error: "No assignment found for this role" }, status: :unprocessable_content }
        end
        return
      end

      # Only Person assignables can be tracked as vacated_by
      vacated_by = assignment.assignable_type == "Person" ? assignment.assignable : nil

      ActiveRecord::Base.transaction do
        # Create the vacancy (matching vacancy_controller pattern)
        @vacancy = RoleVacancy.create!(
          show: @show,
          role: role,
          vacated_by: vacated_by,
          vacated_at: Time.current,
          status: :open
        )

        # Remove the assignment
        assignment.destroy!

        # Unfinalize casting since we now have an open role
        @show.reopen_casting! if @show.casting_finalized?
      end

      # Redirect to the vacancy management page
      respond_to do |format|
        format.html { redirect_to manage_casting_vacancy_path(@production, @vacancy) }
        format.json { render json: { success: true, vacancy_id: @vacancy.id, redirect_url: manage_casting_vacancy_path(@production, @vacancy) } }
      end
    rescue ActiveRecord::RecordInvalid => e
      respond_to do |format|
        format.html { redirect_to manage_casting_show_cast_path(@production, @show), alert: e.message }
        format.json { render json: { error: e.message }, status: :unprocessable_content }
      end
    end

    # Notify a chosen subset of the cast without finalizing (locking) the whole show.
    # A performer can see their assignment once notified, so this lets managers tell
    # already-cast people while other roles are still being filled.
    def notify_cast
      cast_keys = parse_assignable_keys(params[:assignable_keys])
      removed_keys = parse_assignable_keys(params[:removed_keys])

      # The contracted shows ticked in the window: their contracts' people
      contract_spots = Array(params[:guest_spot_ids]).map(&:to_i)

      if cast_keys.empty? && removed_keys.empty?
        if contract_spots.any?
          sent = GuestShowNotice.deliver!(@show, contract_spots)
          return redirect_to manage_casting_show_cast_path(@production, @show), status: :see_other,
                             notice: sent.positive? ? "#{helpers.pluralize(sent, 'person')} on the contract #{sent == 1 ? 'was' : 'were'} notified." : "No notifications were sent."
        end
        redirect_to manage_casting_show_cast_path(@production, @show),
                    alert: "Select at least one cast member to notify."
        return
      end

      # The words in the modal were written for this show and its linked
      # shows ("November 25 & November 28"), so the defaults they're compared
      # with have to be too. Without this a linked show's untouched notice
      # read as the manager's own words and went out as a Message as well.
      @linked_shows = @show.linked? ? @show.linked_shows.to_a : []

      cast_draft_params = params[:cast_email_draft] || {}
      removed_draft_params = params[:removed_email_draft] || {}
      cast_subject = cast_draft_params[:title].presence || default_cast_email_subject
      cast_body = cast_draft_params[:body].to_s.presence || default_cast_email_body
      removed_subject = removed_draft_params[:title].presence || default_removed_email_subject
      removed_body = removed_draft_params[:body].to_s.presence || default_removed_email_body

      result = deliver_cast_notifications(
        [ @show ],
        cast_subject: cast_subject, cast_body: cast_body,
        removed_subject: removed_subject, removed_body: removed_body,
        cast_keys: cast_keys, removed_keys: removed_keys
      )

      # Notifying the last person locks the show: once every (non-guest) cast
      # member has been notified and the show is fully cast, finalize it.
      locked = autolock_if_complete!(
        cast_subject: cast_subject, cast_body: cast_body,
        removed_subject: removed_subject, removed_body: removed_body
      )

      notified = result[:cast_count]
      removed = result[:removed_count]
      parts = []
      parts << "notified #{notified} cast member#{'s' unless notified == 1}" if notified.positive?
      parts << "sent #{removed} removal notice#{'s' unless removed == 1}" if removed.positive?
      on_contracts = GuestShowNotice.deliver!(@show, contract_spots)
      notice = parts.any? ? "Cast #{parts.join(' and ')}." : "No notifications were sent."
      notice += " #{helpers.pluralize(on_contracts, 'person')} on a contract #{on_contracts == 1 ? 'was' : 'were'} notified too." if on_contracts.positive?
      notice += " Everyone's been notified — casting is now finalized." if locked
      redirect_to manage_casting_show_cast_path(@production, @show), notice: notice
    end

    def reopen_casting
      # Reopen this show and all linked shows
      shows_to_reopen = [ @show ]
      if @show.linked?
        shows_to_reopen += @show.linked_shows.select(&:casting_finalized?)
      end

      shows_to_reopen.each(&:reopen_casting!)

      if shows_to_reopen.count > 1
        redirect_to manage_casting_show_cast_path(@production, @show),
                    notice: "Casting reopened for #{shows_to_reopen.count} linked events. You can now make changes."
      else
        redirect_to manage_casting_show_cast_path(@production, @show),
                    notice: "Casting reopened. You can now make changes."
      end
    end

    # The shows that can go in a spot kept for one, drawn beside the cast
    # the way the people who can fill a spot are.
    def show_choices
      @role = @show.available_roles.find_by(id: params[:slot])
      return head(:not_found) unless @role&.show_to_choose?

      @choices = @show.shows_on_during
      render partial: "manage/casting/show_choices"
    end

    # One person's own call for this date: the earliest they are needed.
    # Empty clears it, and the date's call time is theirs again.
    def set_call_time
      # Only someone cast in this date, so the person is this organization's
      person = @show.show_person_role_assignments.where(assignable_type: "Person", assignable_id: params[:person_id]).includes(:assignable).first&.assignable
      return redirect_to(manage_casting_show_cast_path(@production, @show), alert: "They are not cast in this date.", status: :see_other) unless person

      minute = SpotTimes.minute(params[:call_at])
      call = CastCallTime.find_or_initialize_by(show_id: @show.id, person_id: person.id)
      if minute
        call.update!(minute: minute)
      elsif call.persisted?
        call.destroy!
      end
      redirect_to manage_casting_show_cast_path(@production, @show), status: :see_other,
                  notice: (minute ? "#{person.name} is called at #{SpotTimes.clock(minute)}." : "#{person.name} is called with everyone else.")
    end

    # Make the linked dates match this one (LinkedCastSync). The cast page
    # does it by itself after every change; this is the same step by hand.
    def copy_cast_to_linked
      reached = LinkedCastSync.new(@show).push!
      redirect_to manage_casting_show_cast_path(@production, @show),
                  (reached.positive? ? { notice: "The linked dates have this date’s roles and cast." } : { alert: "This date is cast on its own, so nothing was copied." })
    rescue ActiveRecord::RecordInvalid => e
      redirect_to manage_casting_show_cast_path(@production, @show), alert: "The linked dates could not be changed: #{e.message}"
    end

    private

    def refuse(words, **more)
      render json: { error: words, **more }, status: :unprocessable_content
    end

    # What the board is drawn from: its roles or acts, who is cast in each,
    # and what there is to know about them.
    def load_board
      @board ||= board_mode
      @roles = @show.available_roles.reload.to_a
      # Every role on this board belongs to @production: pin the association so
      # per-role mode checks (Role#act?/#display_name) don't each hit the DB.
      @roles.each { |role| role.association(:production).target = @production }
      @assignments = @show.show_person_role_assignments.includes(:role, :assignable).reload.to_a
      people = @assignments.filter_map(&:assignable).uniq
      ActiveRecord::Associations::Preloader.new(records: people, associations: { profile_headshots: { image_attachment: :blob } }).call
      @assignments_by_role_id = @assignments.group_by(&:role_id)
      @availability = ShowAvailability.where(show_id: @show.id, available_entity_type: "Person", available_entity_id: people.map(&:id)).index_by(&:available_entity_id)
      @conflicts_by_member = CastingConflicts.busy_map(show: @show, members: people)
      @open_vacancies = @show.linked? ? {} : @show.role_vacancies.active.includes(:vacated_by).group_by(&:role_id)
      @cant_make_it = @show.cant_make_it_vacancies_by_assignment
      @notified_keys = @show.notified_assignable_keys
      @progress = @show.casting_progress
      @linked_shows ||= @show.linked? ? @show.linked_shows.to_a : []
      # Linked dates that keep one cast are in step by themselves, and one
      # cast on its own is meant to differ, so neither holds finalizing back.
      @can_finalize = @progress[:percentage] == 100
      @cast_email_draft = EmailDraft.new(title: default_cast_email_subject, body: default_cast_email_body)
      @removed_email_draft = EmailDraft.new(title: default_removed_email_subject, body: default_removed_email_body)
    end

    # The same board three ways: to cast on, to read once the cast is
    # finalized (with "They can't make it" and reopening), and to look at
    # for someone who changes nothing.
    def board_mode
      if !helpers.current_user_can_manage?(@production) then :look
      elsif @show.casting_finalized? then :finalized
      else :cast
      end
    end

    # The board's pieces, drawn again after a change.
    def render_board(push: true, **more)
      # Linked dates that keep one cast take this change with it.
      LinkedCastSync.new(@show).push! if push
      SpotTimes.sort!(@show)
      load_board
      draw = ->(partial) { render_to_string(partial: "manage/casting/#{partial}", formats: [ :html ]) }
      render json: {
        bar_html: draw.call("board_bar"), task_html: draw.call("board_task"), roles_html: draw.call("board_rows"), foot_html: draw.call("board_foot"),
        notify_modal_html: draw.call("notify_modal"),
        can_finalize: @can_finalize,
        progress: { assignment_count: @progress[:filled], role_count: @progress[:total], percentage: @progress[:percentage] }, **more
      }
    end

    # Roles owned by the current org — through their production, so both
    # production-level (show_id nil) and show-level roles are covered.
    def org_scoped_roles
      Role.joins(:production).where(productions: { organization_id: Current.organization.id })
    end

    # Resolve an assign-request's role_id against THIS show's current lineup.
    # Only lineup roles are castable — an org-valid role from another show or
    # the production's default list must never take an assignment here (it
    # renders nowhere on this board but still counts, wedging progress >100%).
    #
    # A stale page is the real-world way that happens: the board serves
    # production role ids until the show materializes its own copies; a tab
    # opened before that still posts the old ids. Those remap to the copy by
    # match key (name + ordinal), so the open tab keeps working. Anything else
    # renders an error and returns nil — callers bail on nil.
    def resolve_show_role(role_id)
      role = @show.available_roles.find_by(id: role_id)
      return role if role

      source = org_scoped_roles.find(role_id)
      if @show.use_custom_roles? && source.show_id.nil? && source.production_id == @production.id
        key = Role.match_key_for(source, source.siblings.to_a)
        target = Role.match_keys_for(@show.custom_roles.to_a)[key]
        return target if target
      end

      render_stale_lineup_error
      nil
    end

    def render_stale_lineup_error
      render json: { error: "This show's lineup has changed — reload the page and try again." }, status: :unprocessable_content
    end

    # When the prospective member is double-booked at an overlapping time or
    # declared unavailable, render a 409 the client turns into the conflict
    # modal, and return true. allow_conflicts (set by "Cast anyway") skips the
    # check entirely.
    def render_conflict_response(assignable)
      return false if params[:allow_conflicts].present?

      conflicts = CastingConflicts.for_member(show: @show, assignable: assignable)
      return false if conflicts.empty?

      render json: {
        conflict: true,
        member_name: assignable.name,
        conflicts: conflicts.map { |c| { kind: c.kind, message: c.message } }
      }, status: :conflict
      true
    end

    def check_not_third_party
      if @production.type_third_party?
        redirect_to manage_shows_path(@production), alert: "Casting is not available for third-party productions"
      elsif @production.type_course?
        redirect_to manage_course_offerings_path, alert: "Courses don't use casting."
      end
    end

    # Sync roles from source to target show
    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end
      @production = Current.organization.productions.find(params.require(:production_id))
      sync_current_production(@production)
    end

    def set_show
      @show = @production.shows.find(params[:show_id])
    end

    # True when every non-guest assignment on the show has been announced —
    # role-aware, so a notified performer's NEW act still blocks "fully
    # notified". Guests can't be notified, so they don't block it.
    def all_notifiable_notified?(show)
      notified = show.notified_assignable_keys
      notifiable = show.show_person_role_assignments.reject(&:guest?)
      notifiable.any? && notifiable.all? { |a| notified.include?([ a.assignable_type, a.assignable_id, a.role_id ]) }
    end

    # Lock the show once it's fully cast and everyone (non-guest) is notified.
    # Linked dates that keep one cast are finalized together
    # (notifying any still-unnotified members on the linked shows first).
    # Returns true if it locked.
    def autolock_if_complete!(cast_subject:, cast_body:, removed_subject:, removed_body:)
      return false unless @show.fully_cast? && all_notifiable_notified?(@show)

      shows_to_lock = [ @show ]
      # The linked dates that keep one cast with this one go with it; a
      # date cast on its own is finalized from its own page.
      shows_to_lock += LinkedCastSync.new(@show).peers.reject(&:casting_finalized?)

      # Notify anyone still unnotified across the group (e.g. linked siblings), then lock.
      deliver_cast_notifications(
        shows_to_lock,
        cast_subject: cast_subject, cast_body: cast_body,
        removed_subject: removed_subject, removed_body: removed_body
      )
      shows_to_lock.each do |s|
        s.role_vacancies.open.update_all(status: :filled, filled_at: Time.current)
        s.finalize_casting!
      end
      true
    end

    # Parse ["Person:48", "Person:51"] request params into a Set of [type, id] keys.
    def parse_assignable_keys(raw)
      Array(raw).filter_map do |key|
        type, id = key.to_s.split(":", 2)
        next if type.blank? || id.blank?
        [ type, id.to_i ]
      end.to_set
    end

    # Send cast/removed notifications for the given shows and record them, WITHOUT
    # finalizing (locking) any show. Shared by finalize_casting (all members) and
    # notify_cast (a chosen subset). When cast_keys/removed_keys are given, only
    # those [type, id] assignables are notified; nil means "everyone applicable".
    # Returns { cast_count:, removed_count: } (number of people emailed).
    def deliver_cast_notifications(shows, cast_subject:, cast_body:, removed_subject:, removed_body:, cast_keys: nil, removed_keys: nil)
      cast_notifications_by_person = {}
      removed_notifications_by_person = {}

      shows.each do |show|
        show.unnotified_cast_members.each do |a|
          next unless a.role
          next if a.guest?
          next unless a.assignable
          next if cast_keys && !cast_keys.include?([ a.assignable_type, a.assignable_id ])

          person = a.assignable
          next unless person&.email.present?
          (cast_notifications_by_person[person] ||= []) << { show: show, role: a.role, assignable: a.assignable }
        end

        show.removed_cast_members.each do |assignable|
          next unless assignable
          next if removed_keys && !removed_keys.include?([ assignable.class.name, assignable.id ])

          prev_notification = show.show_cast_notifications.cast_notifications
                                  .where(assignable: assignable).order(notified_at: :desc).first
          # The role may be gone (act cut from the running order) — the notice
          # still goes out; the labeler falls back to a generic spot.
          next unless prev_notification

          next unless assignable.email.present?
          (removed_notifications_by_person[assignable] ||= []) << { show: show, role: prev_notification.role, assignable: assignable }
        end
      end

      # Batch multiple recipients so they're tracked/grouped together.
      total_recipients = cast_notifications_by_person.size + removed_notifications_by_person.size
      email_batch = nil
      if total_recipients > 1
        email_batch = EmailBatch.create!(
          user: Current.user, subject: cast_subject, recipient_count: total_recipients, sent_at: Time.current
        )
      end

      # Their own words, or the template's? (V1.1 plan §9, option 3: always a
      # Notification; a Message from the manager too when they changed it.)
      cast_custom = ManagerWords.changed?([ cast_subject, default_cast_email_subject ], [ cast_body, default_cast_email_body ])
      removed_custom = ManagerWords.changed?([ removed_subject, default_removed_email_subject ], [ removed_body, default_removed_email_body ])

      cast_notifications_by_person.each do |person, assignments|
        send_consolidated_cast_email(person, assignments, cast_body, cast_subject, :cast, email_batch_id: email_batch&.id, custom_words: cast_custom)
      end
      removed_notifications_by_person.each do |person, assignments|
        send_consolidated_cast_email(person, assignments, removed_body, removed_subject, :removed, email_batch_id: email_batch&.id, custom_words: removed_custom)
      end

      # Record notification state (mirrors the recipient filtering above).
      shows.each do |show|
        show.unnotified_cast_members.each do |a|
          next unless a.role
          next if a.guest?
          next if cast_keys && !cast_keys.include?([ a.assignable_type, a.assignable_id ])

          show.show_cast_notifications.find_or_initialize_by(assignable: a.assignable, role: a.role)
              .update!(notification_type: :cast, notified_at: Time.current, email_body: cast_body)
        end

        show.removed_cast_members.each do |assignable|
          next if removed_keys && !removed_keys.include?([ assignable.class.name, assignable.id ])
          show.show_cast_notifications.where(assignable: assignable, notification_type: :cast).destroy_all
        end
      end

      { cast_count: cast_notifications_by_person.size, removed_count: removed_notifications_by_person.size }
    end

    def email_draft_params
      params.require(:email_draft).permit(:title, :body)
    end

    # Send a single consolidated email to a person with all their assignments across linked shows
    def send_consolidated_cast_email(person, assignments, email_body, subject, notification_type, email_batch_id: nil, custom_words: nil)
      # The email_body is the template with {{placeholders}} (from the preview editor).
      # Personalize it for this specific recipient by substituting their actual values.
      shows = assignments.map { |a| a[:show] }.uniq.sort_by(&:date_and_time)
      # Label each role in the show it was given for (a show may override the
      # production's casting style); on an act-based show a person's
      # same-named acts group ("2 acts as Magic (Acts 1 and 3)").
      role_names = assignments.group_by { |a| a[:show] }.flat_map do |show, show_assignments|
        ActAssignmentLabeler.labels(show_assignments.map { |a| a[:role] }, show: show)
      end.uniq
      # A removed notice whose act was itself cut has no role left to name.
      role_names = [ "your spot in this show" ] if role_names.empty?
      dates = shows.map { |s| s.date_and_time.strftime("%B %-d") }.uniq
      show_dates = dates.count > 2 ? "#{dates.first} - #{dates.last}" : dates.join(" & ")
      # Their own times on each date, when the spots or their call have one
      shows_list = shows.map do |s|
        night = notification_type == :cast ? SpotTimes.night(s, person, roles: assignments.select { |a| a[:show] == s }.filter_map { |a| a[:role] }.uniq) : nil
        own = night&.timed? ? " " + [ night.parts.filter_map { |part| "#{part[:label]}#{part[:shared] ? ', needed' : ' at about'} #{part[:words]}" if part[:words] }.to_sentence.presence,
                                      ("Your call is #{night.call.strftime('%-l:%M %p')}" if night.call) ].compact.join(". ") + "." : ""
        "<li>#{s.date_and_time.strftime('%A, %B %-d at %-l:%M %p')}: #{ERB::Util.h(s.display_name)}.#{ERB::Util.h(own)}</li>"
      end.join("\n")

      # An MC on an act-based night holds a show role, not an act — the word
      # follows what this person was actually given.
      unit = assignments.any? { |a| a[:role]&.act?(show: a[:show]) } ? "act" : "role"

      # Where their friends buy (TicketLink), for a template that shares it;
      # blank when there's nothing to link. Worked out before the hash: the
      # communications check reads `word:` inside it as template variables.
      ticket_link = shows.first ? TicketLink.for(shows.first, public: true).url.to_s : ""

      variables = {
        "production_name" => @production.name,
        "show_dates" => show_dates,
        "shows_list" => shows_list,
        "role_name" => role_names.join(", "),
        "role_names" => role_names.join(", "),
        "casting_unit" => unit,
        "casting_units" => unit.pluralize,
        "ticket_link" => ticket_link
      }

      # Interpolate {{placeholders}} in the body and subject
      personalized_body = email_body.dup
      personalized_subject = subject.dup
      variables.each do |key, value|
        personalized_body.gsub!(/\{\{\s*#{Regexp.escape(key)}\s*\}\}/, value.to_s)
        personalized_subject.gsub!(/\{\{\s*#{Regexp.escape(key)}\s*\}\}/, value.to_s)
      end

      # During the Venmo/Zelle -> bank transition, remind cast members who haven't
      # connected a bank yet to set up payment — appended only to their message,
      # and invisible to anyone already set up.
      personalized_body += payment_setup_nudge_html if notification_type == :cast && payment_nudge_needed?(person)

      # Use the first show as the primary for the mailer (it needs a show reference)
      primary_show = assignments.first[:show]

      if notification_type == :cast
        CastingNotificationService.send_cast_notification(
          person: person,
          show: primary_show,
          production: @production,
          sender: Current.user,
          body: personalized_body,
          subject: personalized_subject,
          email_batch_id: email_batch_id,
          custom_words: custom_words
        )
      else
        CastingNotificationService.send_removed_notification(
          person: person,
          show: primary_show,
          production: @production,
          sender: Current.user,
          body: personalized_body,
          subject: personalized_subject,
          email_batch_id: email_batch_id,
          custom_words: custom_words
        )
      end
    end

    # Whether to append the "set up your payment details" nudge for this recipient:
    # they can't be paid to a bank yet, and the nudge template is seeded.
    def payment_nudge_needed?(person)
      person.respond_to?(:can_receive_payouts?) && !person.can_receive_payouts? &&
        ContentTemplateService.exists?("payment_setup_nudge")
    end

    # The seeded nudge snippet, rendered with the recipient's setup URL.
    def payment_setup_nudge_html
      ContentTemplateService.render_body("payment_setup_nudge", { "payment_setup_url" => my_payments_setup_url })
    rescue ContentTemplateService::TemplateNotFoundError
      ""
    end

    def default_cast_email_subject
      ContentTemplateService.render_subject("cast_notification", build_casting_email_variables)
    rescue ContentTemplateService::TemplateNotFoundError
      "Cast Confirmation"
    end

    def default_cast_email_body
      template = ContentTemplate.active.find_by(key: "cast_notification")
      template&.body || ""
    end

    def default_removed_email_subject
      variables = build_casting_email_variables
      ContentTemplateService.render_subject("removed_from_cast_notification", variables)
    end

    def default_removed_email_body
      template = ContentTemplate.active.find_by(key: "removed_from_cast_notification")
      template&.body || ""
    end

    # Build variables for casting email templates
    def build_casting_email_variables
      all_shows = if @show.linked? && @linked_shows.present? && @linked_shows.any?
                    [ @show ] + @linked_shows
      else
                    [ @show ]
      end

      sorted_shows = all_shows.sort_by(&:date_and_time)
      dates = sorted_shows.map { |s| s.date_and_time.strftime("%B %-d") }.uniq

      show_dates = if dates.count > 2
                     "#{dates.first} - #{dates.last}"
      else
                     dates.join(" & ")
      end

      shows_list = sorted_shows.map do |s|
        show_name = s.display_name
        date = s.date_and_time.strftime("%A, %B %-d at %-l:%M %p")
        "<li>#{date}: #{show_name}</li>"
      end.join("\n")

      # Every label the cast holds across the show(s), for the preview: plain
      # role names, or on an act-based show the grouped act labels a person
      # would see ("Magic (Act 3)", "2 acts as Magic (Acts 1 and 3)").
      role_names = all_shows.flat_map do |s|
        assignments = s.show_person_role_assignments.includes(:role).to_a
        numbers = Role.lineup_numbers_for(s.available_roles.to_a)
        assignments.group_by { |a| [ a.assignable_type, a.assignable_id ] }.values.flat_map do |mine|
          ActAssignmentLabeler.labels(mine.map(&:role), show: s, numbers: numbers)
        end
      end.uniq
      role_name = role_names.first || "Cast Member"
      role_names_list = role_names.join(", ")

      {
        production_name: @production.name,
        show_dates: show_dates,
        shows_list: shows_list,
        role_name: role_name,
        role_names: role_names_list,
        casting_unit: casting_unit_word,
        casting_units: casting_unit_word.pluralize
      }
    end

    # The word a cast notification uses for what a person was given:
    # "act" when the show is cast by acts, "role" otherwise. The show's
    # effective mode wins (it may override the production's).
    def casting_unit_word
      (@show || @production)&.act_based? ? "act" : "role"
    end
  end
end
