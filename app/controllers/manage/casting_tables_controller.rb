# frozen_string_literal: true

module Manage
  class CastingTablesController < Manage::ManageController
    before_action :ensure_user_is_manager, except: [ :index, :show ]
    before_action :set_casting_table, only: [ :show, :update, :cell, :spot, :assign, :unassign, :summary, :finalize, :resend_notifications, :contents, :add_member, :destroy ]

    def index
      @casting_tables = Current.organization.casting_tables.includes(:productions, :shows, :casting_table_members).order(created_at: :desc).to_a
      @productions = Current.user.accessible_productions.castable.order(:name).to_a
    end

    # The table, full screen on the seat chart designer's frame: people down
    # the side and dates across the top, or the other way round.
    def show
      @board = CastingTableBoard.new(@casting_table)
      session[:casting_table_by] = params[:by] if %w[people dates].include?(params[:by])
      @by_dates = session[:casting_table_by] == "dates"
      @can_change = @casting_table.draft? && helpers.current_user_can_manage?
      load_contents if @can_change
      render layout: "designer"
    end

    # A new table from the window on the list: a name, a production's dates,
    # and the people in the pools chosen. More dates and people are added on
    # the table.
    def create
      production = Current.user.accessible_productions.castable.find_by(id: params[:production_id])
      shows = production ? addable_shows([ production ]).where(id: Array(params[:show_ids])).to_a : []
      return redirect_to(manage_casting_tables_path, alert: "Choose at least one date for the table.") if shows.empty?

      pools = TalentPool.where(id: pools_for(production).map(&:id) & Array(params[:pool_ids]).map(&:to_i))
      person_ids = TalentPoolMembership.where(talent_pool: pools, member_type: "Person").pluck(:member_id) & CastFrom.person_ids([ production.id ])
      name = params[:name].to_s.squish.presence || "#{production.name}, #{shows.first.date_and_time.strftime('%B %-d')} to #{shows.last.date_and_time.strftime('%B %-d')}"
      table = nil
      CastingTable.transaction do
        table = Current.organization.casting_tables.create!(name: name, status: "draft", created_by: Current.user)
        table.casting_table_productions.create!(production: production)
        shows.each { |show| table.casting_table_events.create!(show: show) }
        person_ids.uniq.each { |id| table.casting_table_members.create!(memberable_type: "Person", memberable_id: id) }
      end
      redirect_to manage_casting_table_path(table)
    end

    # The dates and pools of one production, for the new table window
    def options
      @production = Current.user.accessible_productions.castable.find_by(id: params[:production_id])
      return head(:not_found) unless @production

      @shows = addable_shows([ @production ]).to_a
      @pools = pools_for(@production)
      render partial: "manage/casting_tables/options"
    end

    def update
      if @casting_table.update(casting_table_params)
        redirect_to manage_casting_table_path(@casting_table)
      else
        redirect_back fallback_location: manage_casting_table_path(@casting_table), alert: @casting_table.errors.full_messages.join(", ")
      end
    end

    # Delete a DRAFT casting table. A draft only holds suggested (draft)
    # assignments — it never created real ShowPersonRoleAssignments (those come
    # only from finalize!) — so destroying it (cascade removes the draft
    # assignments, members, events, production links) puts everything back to how
    # it was before the table, without touching any real casting. Finalized tables
    # must be unfinalized first (which removes their real assignments).
    def destroy
      unless @casting_table.draft?
        redirect_to manage_casting_table_path(@casting_table),
                    alert: "Only a draft casting table can be deleted. This one is finalized, and its cast is real."
        return
      end

      name = @casting_table.name
      @casting_table.destroy!
      redirect_to manage_casting_tables_path,
                  notice: "Casting table “#{name}” was deleted, with what was chosen on it."
    end

    # AJAX: the panel behind a cell — the lineup in order, who's in each slot,
    # what this member holds, and anything that collides tonight.
    def cell
      show, member = resolve_cell
      return if show.nil?

      render json: { picker_html: render_picker(show, member) }
    end

    # AJAX: Add a draft assignment
    def assign
      unless @casting_table.draft?
        render json: { error: "Cannot modify finalized casting table" }, status: :unprocessable_content
        return
      end

      show, member = resolve_cell
      return if show.nil?

      role = resolve_show_role(show, params[:role_id])
      return if role.nil?

      # An intermission is not a thing anybody is cast in. Validated on the model
      # too, so every writer is covered; caught here for a readable message.
      if role.break?
        render json: { error: "#{role.name} is an intermission — there's nothing to cast." },
               status: :unprocessable_content and return
      end

      taken = @casting_table.casting_table_draft_assignments.where(show_id: show.id, role_id: role.id).count +
              ShowPersonRoleAssignment.where(show_id: show.id, role_id: role.id).count
      if taken >= role.total_slots
        render json: { error: "#{role.name} is already full (#{role.total_slots} allowed)." },
               status: :unprocessable_content and return
      end

      # A batch board is the likeliest place to double-book somebody, so the
      # conflict check the show board has runs here too. Unless the caller already
      # said to go ahead, it answers 409 with the same shape the conflict modal
      # reads.
      unless params[:force].to_s == "true"
        conflicts = CastingConflicts.for_member(show: show, assignable: member)
        if conflicts.any?
          render json: { conflicts: conflicts.map { |c| { kind: c.kind, message: c.message } } },
                 status: :conflict and return
        end
      end

      @casting_table.casting_table_draft_assignments.find_or_create_by!(
        show_id: show.id, role_id: role.id,
        assignable_type: member.class.name, assignable_id: member.id
      )

      render json: cell_refresh(show, member)
    rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid => e
      render json: { error: e.message }, status: :unprocessable_content
    end

    # AJAX: Remove a draft assignment
    def unassign
      unless @casting_table.draft?
        render json: { error: "Cannot modify finalized casting table" }, status: :unprocessable_content
        return
      end

      show, member = resolve_cell
      return if show.nil?

      # The role is required. Without it this picked an arbitrary one of the
      # member's assignments for the night, so on an act-based show "remove" took
      # away whichever act the database happened to return first.
      role = resolve_show_role(show, params[:role_id])
      return if role.nil?

      draft = @casting_table.casting_table_draft_assignments.find_by(
        show_id: show.id, role_id: role.id,
        assignable_type: member.class.name, assignable_id: member.id
      )

      unless draft
        render json: { error: "That assignment isn't on this table." }, status: :not_found and return
      end

      draft.destroy
      render json: cell_refresh(show, member)
    end

    # Summary/confirmation before finalization
    def summary
      @shows = @casting_table.shows.order(:date_and_time).includes(:production)
      @draft_assignments = @casting_table.casting_table_draft_assignments
                                          .includes(:show, :role)
                                          .order("shows.date_and_time")

      # Group by show
      @assignments_by_show = @draft_assignments.group_by(&:show)

      # Get unique people who will be notified
      person_ids = @draft_assignments.where(assignable_type: "Person").pluck(:assignable_id).uniq

      @people_to_notify = Person.where(id: person_ids).includes(:user).order(:name)

      # Load notification history for finalized casting tables
      if @casting_table.finalized?
        # Get all notifications for the shows in this casting table
        show_ids = @casting_table.shows.pluck(:id)
        @notifications = ShowCastNotification.where(show_id: show_ids)
                                              .where(notification_type: :cast)
                                              .includes(:assignable)
                                              .order(notified_at: :desc)

        # Group by person to show notification summary
        @notified_people = @notifications.select { |n| n.assignable_type == "Person" }
                                          .group_by(&:assignable)
                                          .transform_values { |notifs| notifs.max_by(&:notified_at) }
      end
    end

    def finalize
      unless @casting_table.draft?
        redirect_to manage_casting_table_path(@casting_table), alert: "This table is already finalized."
        return
      end

      if @casting_table.casting_table_draft_assignments.empty?
        redirect_to manage_casting_table_path(@casting_table), alert: "Nobody is chosen on this table yet."
        return
      end

      notify = params[:notify] == "1"

      if @casting_table.finalize!.then { |done| done && @casting_table.update(finalized_by: Current.user) }
        if notify
          # Queue notification emails and record that we sent them
          send_casting_notifications
          @casting_table.record_notifications!
          redirect_to manage_casting_table_path(@casting_table), notice: "The cast is finalized, and everyone was notified."
        else
          redirect_to manage_casting_table_path(@casting_table), notice: "The cast is finalized."
        end
      else
        redirect_to manage_casting_table_summary_path(@casting_table), alert: "The cast could not be finalized. Try again."
      end
    end

    def resend_notifications
      unless @casting_table.finalized?
        redirect_to manage_casting_table_path(@casting_table), alert: "This table is not finalized yet."
        return
      end

      # Resend notifications to all people who were cast
      send_casting_notifications
      @casting_table.record_notifications!

      redirect_to manage_casting_table_summary_path(@casting_table), notice: "Everyone in the cast was notified again."
    end

    # Edit events page
    # Dates and people, from the window on the table: what is checked is on
    # the table. Taking a date or a person off discards what was chosen for
    # them here; what is already cast is real and stays.
    def contents
      return redirect_to(manage_casting_table_path(@casting_table), alert: "A finalized casting table keeps its dates and people.") unless @casting_table.draft?

      load_contents
      show_ids = (@candidate_shows.map(&:id) & Array(params[:show_ids]).map(&:to_i))
      return redirect_to(manage_casting_table_path(@casting_table), alert: "A casting table needs at least one date.") if show_ids.empty?

      person_ids = Current.organization.people.where(id: Array(params[:person_ids])).pluck(:id)
      dropped = 0
      CastingTable.transaction do
        gone = @casting_table.casting_table_events.where.not(show_id: show_ids)
        dropped += @casting_table.casting_table_draft_assignments.where(show_id: gone.select(:show_id)).delete_all
        gone.destroy_all
        (show_ids - @casting_table.casting_table_events.pluck(:show_id)).each { |id| @casting_table.casting_table_events.create!(show_id: id) }
        Show.where(id: show_ids).distinct.pluck(:production_id).each { |id| @casting_table.casting_table_productions.find_or_create_by!(production_id: id) }

        left = @casting_table.casting_table_members.where(memberable_type: "Person").where.not(memberable_id: person_ids)
        dropped += @casting_table.casting_table_draft_assignments.where(assignable_type: "Person", assignable_id: left.select(:memberable_id)).delete_all
        left.destroy_all
        (person_ids - @casting_table.casting_table_members.where(memberable_type: "Person").pluck(:memberable_id)).each do |id|
          @casting_table.casting_table_members.create!(memberable_type: "Person", memberable_id: id)
        end
      end
      redirect_to manage_casting_table_path(@casting_table),
                  notice: dropped.zero? ? nil : "#{dropped} #{dropped == 1 ? 'choice was' : 'choices were'} discarded with what you took off the table."
    end

    # One spot on one date, for a phone: the people on the table, available
    # first, to choose from.
    def spot
      show = @casting_table.shows.find_by(id: params[:show_id])
      role = show && show.available_roles.find_by(id: params[:role_id])
      return render(json: { error: "That date or spot is no longer on this table." }, status: :unprocessable_content) unless role && !role.break?

      board = CastingTableBoard.new(@casting_table)
      render json: { picker_html: render_to_string(partial: "manage/casting_tables/spot_picker", locals: { board: board, show: show, role: role }, formats: [ :html ]) }
    end

    def add_member
      unless @casting_table.draft?
        redirect_to manage_casting_table_path(@casting_table), alert: "A finalized casting table keeps its dates and people."
        return
      end

      memberable_type = params[:memberable_type]
      memberable_id = params[:memberable_id]

      unless memberable_type == "Person"
        redirect_to manage_casting_table_path(@casting_table), alert: "That person could not be added."
        return
      end

      # Verify the member belongs to this organization
      memberable = Current.organization.people.find_by(id: memberable_id)

      unless memberable
        redirect_to manage_casting_table_path(@casting_table), alert: "That person could not be found."
        return
      end

      # Check if already in this casting table
      if @casting_table.casting_table_members.exists?(memberable_type: memberable_type, memberable_id: memberable_id)
        redirect_to manage_casting_table_path(@casting_table), alert: "They are already on this table."
        return
      end

      @casting_table.casting_table_members.create!(memberable: memberable)

      redirect_to manage_casting_table_path(@casting_table), notice: "#{memberable.name} is on the table."
    end

    private

    def set_casting_table
      @casting_table = Current.organization.casting_tables.find(params[:id])
    end

    def casting_table_params
      params.require(:casting_table).permit(:name)
    end

    # The (show, member) a cell request is about, checked against this table.
    # Renders the error and returns nil when either is foreign to it.
    def resolve_cell
      unless @casting_table.draft? || action_name == "cell"
        render json: { error: "This casting table is finalized." }, status: :unprocessable_content
        return nil
      end

      show = @casting_table.shows.find_by(id: params[:show_id])
      type = params[:assignable_type]
      id = params[:assignable_id].to_i

      unless show && type == "Person" &&
             @casting_table.casting_table_members.exists?(memberable_type: type, memberable_id: id)
        render json: { error: "That event or member isn't on this casting table." }, status: :unprocessable_content
        return nil
      end

      member = type.constantize.find_by(id: id)
      if member.nil?
        render json: { error: "That member no longer exists." }, status: :unprocessable_content
        return nil
      end

      [ show, member ]
    end

    # Resolve a posted role id against THIS show's current lineup.
    #
    # The old scoping accepted any role belonging to one of the table's
    # productions — and a show's custom lineup roles carry production_id too, so a
    # role from a DIFFERENT show's lineup passed. It rendered nowhere but still
    # counted, wedging progress past 100%. A stale tab is the ordinary way that
    # happens: the board serves production role ids until a show materializes its
    # own copies, so those remap by match key and the open tab keeps working.
    def resolve_show_role(show, role_id)
      role = show.available_roles.find_by(id: role_id)
      return role if role

      source = Role.joins(:production)
                   .where(productions: { organization_id: Current.organization.id })
                   .find_by(id: role_id)
      if source && show.use_custom_roles? && source.show_id.nil? && source.production_id == show.production_id
        key = Role.match_key_for(source, source.siblings.to_a)
        target = Role.match_keys_for(show.available_roles.to_a)[key]
        return target if target
      end

      render json: { error: "This show's lineup has changed — reload the page and try again." },
             status: :unprocessable_content
      nil
    end

    def cell_for(show, member)
      CastingTableCell.new(casting_table: @casting_table, show: show, member: member)
    end

    def render_picker(show, member)
      render_to_string(partial: "manage/casting_tables/cell_picker",
                       locals: { cell: cell_for(show, member) }, formats: [ :html ])
    end

    # Everything the board needs to redraw after a change: the cell itself, the
    # reopened picker, and the three tallies. Rendered server-side rather than
    # patched up in JavaScript — the old client-side surgery guessed at role
    # identity by name and could not show a second act at all.
    def cell_refresh(show, member)
      board = CastingTableBoard.new(@casting_table)
      checks = board.checks
      {
        show_id: show.id, person_id: member.id,
        square_html: render_to_string(partial: "manage/casting_tables/square", locals: { board: board, show: show, person: member, can_change: @casting_table.draft? }, formats: [ :html ]),
        picker_html: render_picker(show, member),
        date_html: render_to_string(partial: "manage/casting_tables/date", locals: { board: board, show: show, can_change: @casting_table.draft? }, formats: [ :html ]),
        head: "#{board.filled(show)} of #{board.spots(show)}", full: board.full?(show),
        times: board.times(board.people.find { |one| one.id == member.id } || member),
        tally: helpers.casting_table_tally(board),
        checks: checks.size,
        checks_html: render_to_string(partial: "manage/casting_tables/checks", locals: { checks: checks }, formats: [ :html ])
      }
    end

    # Every date that could be on a table: upcoming, cast here, and not held
    # by a finalized table
    def addable_shows(productions)
      Show.where(production: productions, canceled: false, casting_enabled: true).where("date_and_time > ?", Time.current)
          .where.not(id: CastingTableEvent.joins(:casting_table).where(casting_tables: { status: "finalized" }).select(:show_id))
          .order(:date_and_time)
    end

    def pools_for(production) = [ production.talent_pool, *production.used_pools.order(:name) ].compact.uniq

    # For the Dates and people window: the dates the table could hold, by
    # production, and everyone its productions cast from
    def load_contents
      @castable_productions = Current.user.accessible_productions.castable.order(:name).to_a
      on_table = @casting_table.shows.to_a
      @candidate_shows = (on_table + addable_shows(@castable_productions).includes(:production).to_a).uniq.sort_by(&:date_and_time)
      member_ids = @casting_table.casting_table_members.where(memberable_type: "Person").pluck(:memberable_id)
      @candidate_people = Current.organization.people.where(id: member_ids + CastFrom.person_ids(@casting_table.productions.map(&:id))).order(:name).to_a
      @member_ids = member_ids.to_set
    end

    def send_casting_notifications
      # Group assignments by person
      assignments_by_assignable = @casting_table.casting_table_draft_assignments
                                                 .includes(:show, :role)
                                                 .group_by { |da| [ da.assignable_type, da.assignable_id ] }

      assignments_by_assignable.each do |(type, id), assignments|
        if type == "Person"
          person = Person.find(id)
          next unless person.user.present?

          # Group assignments by production for display
          assignments_by_production = assignments.group_by { |a| a.show.production }

          # Build production names for subject
          production_names = assignments_by_production.keys.map(&:name)
          formatted_names = format_production_names_for_notification(production_names)

          # Build shows list HTML grouped by production
          shows_by_production = build_shows_by_production_html(assignments_by_production)

          rendered = ContentTemplateService.render("casting_table_notification", {
            person_name: person.first_name || "there",
            production_names: formatted_names,
            shows_by_production: shows_by_production
          })

          MessageService.send_direct(
            template_key: "casting_table_notification", push_body: rendered[:push_body],
            sender: nil,
            recipient_person: person,
            subject: rendered[:subject],
            body: rendered[:body],
            production: assignments_by_production.keys.first,
            organization: @casting_table.organization,
            system_generated: true
          )
        end
      end
    end

    def format_production_names_for_notification(names)
      case names.length
      when 0
        ""
      when 1
        names.first
      when 2
        names.join(" and ")
      else
        "#{names[0..-2].join(', ')}, and #{names.last}"
      end
    end

    # Each night lists what the person was given there, labelled the way the
    # cast page labels it: "Magic (Act 3)", or "2 acts as Magic (Acts 1 and 3)"
    # on an act-based show; plain role names otherwise.
    def build_shows_by_production_html(assignments_by_production)
      html = +""
      assignments_by_production.each do |production, prod_assignments|
        html << "<h3>#{ERB::Util.h(production.name)}</h3>\n<ul>\n"
        prod_assignments.group_by(&:show).sort_by { |show, _| show.date_and_time }.each do |show, show_assignments|
          roles = ActAssignmentLabeler.labels(show_assignments.map(&:role), show: show).join(", ")
          date_str = show.date_and_time.strftime("%-m/%-d/%Y %-l %p")
          html << "<li>#{date_str} (#{ERB::Util.h(show.display_name)}): #{ERB::Util.h(roles)}</li>\n"
        end
        html << "</ul>\n"
      end
      html
    end
  end
end
