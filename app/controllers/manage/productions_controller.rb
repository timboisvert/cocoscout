# frozen_string_literal: true

module Manage
  class ProductionsController < Manage::ManageController
    before_action :set_production, only: %i[show edit update destroy confirm_delete archive unarchive check_url_availability update_public_key add_team_member update_team_permission remove_team_member revoke_production_invite agreement_status send_agreement_reminders update_pay update_no_revenue update_services update_documents_link]
    before_action :check_production_access, only: %i[show edit update destroy confirm_delete archive unarchive check_url_availability update_public_key add_team_member update_team_permission remove_team_member revoke_production_invite agreement_status send_agreement_reminders update_pay update_no_revenue update_services update_documents_link]
    before_action :ensure_user_is_manager, only: %i[edit update destroy confirm_delete update_public_key add_team_member update_team_permission remove_team_member agreement_status send_agreement_reminders update_pay update_no_revenue update_services update_documents_link]
    # Performer pay and agreements are Pro, and Pro is the organization's
    # managers' — a production's own manager (a producer) doesn't get them.
    # Archiving is the organization's call too: a production's own producer can't shelve it.
    before_action :ensure_owner_or_manager_only, only: %i[agreement_status send_agreement_reminders update_pay update_no_revenue update_services archive unarchive destroy confirm_delete]

    def index
      @filter = params[:filter] || "all"
      # Archived productions sit behind a Status filter that only the
      # organization's owners and managers see (they're the ones who archive).
      @can_archive = Current.user.superadmin? || Current.organization.manageable_by?(Current.user)
      @status = @can_archive && params[:status] == "archived" ? "archived" : "active"
      @productions = Current.user.accessible_productions(archived: @status == "archived")
        .where(organization: Current.organization)
        .includes(posters: { image_attachment: :blob })
        .order(:name)

      case @filter
      when "first_party"
        @productions = @productions.where(production_type: "in_house")
      when "contract"
        @productions = @productions.where(production_type: "third_party")
      when "course"
        @productions = @productions.where(production_type: "course")
      end

      # Each row carries the production team's headshots (Tim, 2026-10-17:
      # "so I can see the production teams and which ones don't have one"),
      # the invitations still waiting, and the next date.
      ids = @productions.map(&:id)
      @team_by_production = ProductionPermission.where(production_id: ids)
        .includes(user: { default_person: { profile_headshots: { image_attachment: :blob } } })
        .order(:role, :id).group_by(&:production_id)
      @invites_by_production = TeamInvitation.where(production_id: ids, accepted_at: nil).order(:created_at).group_by(&:production_id)
      # And the people on a production's live contracts (the contractor's
      # person and the people they brought, docs/contract_people_plan.md),
      # told apart from the production team: [ [ person, contract ], ... ].
      headshots = { profile_headshots: { image_attachment: :blob } }
      @contract_people_by_production = Contract.where(production_id: ids).where.not(status: %w[draft cancelled])
        .includes(contractor: { person: headshots }, contract_people: { person: headshots }).order(:id)
        .group_by(&:production_id)
        .transform_values do |contracts|
          contracts.flat_map { |contract| ([ contract.contractor&.person ] + contract.contract_people.map(&:person)).compact.map { |person| [ person, contract ] } }
                   .uniq { |person, _contract| person.id }
        end
      @next_show_by_production = Show.where(production_id: ids, canceled: false).upcoming.group(:production_id).minimum(:date_and_time)
    end

    def show
      # Redirect reviewer-only users to the auditions page (check before set_production_in_session)
      unless Current.user.role_for_production(@production).present?
        # Still set the production in session, but don't allow the redirect within it
        session[:current_production_id_for_organization] ||= {}
        session[:current_production_id_for_organization]["#{Current.user&.id}_#{Current.organization&.id}"] = @production.id
        return redirect_to manage_signups_auditions_path(@production)
      end

      set_production_in_session
      return if performed?

      @dashboard = DashboardService.new(@production).generate
      # The production's own page, read-only: what's next, what needs doing,
      # and the way into each part of it (ProductionPage; Tim, 2026-11-08).
      @page = ProductionPage.new(production: @production, user: Current.user, dashboard: @dashboard, cast_loader: method(:build_show_cast))
      @home = @page.home
    end

    def edit
      # Eager load posters for visual assets tab
      @production = Current.organization.productions.includes(:posters).find_by(id: params[:id])
    end

    def update
      process_event_visibility_params
      process_cast_talent_pool_ids_params
      process_show_upcoming_event_types_params

      if @production.update(production_params)
        @production.reload  # Ensure we have the latest data
        set_production_in_session

        respond_to do |format|
          format.turbo_stream do
            render turbo_stream: [
              turbo_stream.update("features_frame", partial: "manage/productions/features_card", locals: { production: @production }),
              turbo_stream.prepend("flash-messages", partial: "shared/notice", locals: { notice: "Production saved" })
            ]
          end
          format.html { redirect_to [ :manage, @production ], notice: "Production was successfully updated", status: :see_other }
        end
      else
        render :edit, status: :unprocessable_content
      end
    end

    def confirm_delete
      # Gather stats about what will be deleted
      @shows_count = @production.shows.count
      @roles_count = @production.roles.count
      @posters_count = @production.posters.count
      @audition_cycles_count = @production.audition_cycles.count
      @questionnaires_count = @production.questionnaires.count
    end

    def check_url_availability
      proposed_key = params[:public_key]&.strip&.downcase

      result = PublicKeyService.validate(proposed_key, entity_type: :production, exclude_entity: @production)

      render json: result
    end

    # Performer pay for a production: the on/off switch (pays_performers) and,
    # when on, which payout calculation its shows start from. Posted by the
    # switch itself (performers_paid only) or by the calculation picker
    # (performers_paid=1 + payout_scheme_id). Turning the switch off is not
    # destructive: the production keeps its calculation rows, they just don't
    # resolve while pay is off; turning it back on picks them up again. Pro
    # only — a free org sees the tab locked.
    # What every show of the production needs (Services tab; after-V1 #6):
    # needs[service_id] = { needed: "1", people: "2" } for each of the
    # organization's services. On a production booked by a contract these are
    # the extras the contract doesn't charge for.
    def update_services
      unless Current.organization.services_available_to?(Current.user)
        redirect_to edit_manage_production_path(@production), alert: "Services are part of CocoScout Pro." and return
      end

      rows = params.fetch(:needs, {})
      ProductionServiceNeed.transaction do
        Current.organization.house_services.each do |service|
          row = rows[service.id.to_s]
          next unless row

          need = @production.production_service_needs.find_or_initialize_by(house_service: service)
          if row[:needed] == "1"
            need.update!(people_count: row[:people].to_i.clamp(1, 20))
          elsif need.persisted?
            need.destroy!
          end
        end
      end
      redirect_to edit_manage_production_path(@production, tab: helpers.production_services_tab(@production)),
                  notice: "What every #{@production.name} show needs is saved."
    end

    def update_pay
      unless Current.organization.feature_available?(:money)
        redirect_to pay_return_path,
                    alert: "Performer pay is part of CocoScout Pro."
        return
      end

      paid = params[:performers_paid] == "1"
      calculation = Current.organization.payout_schemes.active.find_by(id: params[:payout_scheme_id]) if paid && params[:payout_scheme_id].present?

      if paid && params[:payout_scheme_id].present? && calculation.nil?
        redirect_to pay_return_path, alert: "That payout calculation isn't one of yours."
        return
      end

      if paid
        was_off = !@production.pays_performers?
        @production.update!(pays_performers: true)
        if (mode = params[:payout_calculation_mode].presence_in(Production::PAYOUT_CALCULATION_MODES))
          @production.update!(payout_calculation_mode: mode)
        end
        current = PayoutScheme.current_default_for_production(@production)
        if calculation && current != calculation
          # Only THIS production's rows are touched (never the calculation's
          # other productions); pending payouts follow the switch.
          calculation.make_production_scheme!(@production)
        elsif was_off
          # Back on: the rows it kept resolve again; payouts nobody has
          # calculated yet pick them back up.
          ShowPayout.restamp_pending_for_production!(@production, nil)
        end
        notice = if calculation
          "Performers on #{@production.name} are paid using #{calculation.name}."
        elsif current
          "Performer pay is on for #{@production.name}."
        else
          "Performer pay is on for #{@production.name} — now choose its payout calculation."
        end
      else
        # Off pauses pay: rows stay for when it's turned back on; payouts
        # nobody has calculated yet let go of the calculation.
        @production.update!(pays_performers: false)
        ShowPayout.restamp_pending_for_production!(@production, nil)
        notice = "Performers aren't paid on #{@production.name}."
      end

      redirect_to pay_return_path, notice: notice
    end

    # Whether the production takes money at all (Tim, 2026-11-14): its shows
    # settle up as no revenue by themselves (SettleUp.show_piece).
    def update_no_revenue
      none = params[:no_revenue] == "1"
      @production.update!(no_revenue: none)
      notice = none ? "#{@production.name} takes no money: its shows settle up as no revenue by themselves." : "#{@production.name} takes money again: its shows settle up as usual."
      redirect_to edit_manage_production_path(@production, tab: 0), notice: notice
    end

    # The production's shared folder (Documents tab): one link to Google Drive,
    # Dropbox, or OneDrive, and its name. Blank removes it.
    def update_documents_link
      attrs = params.fetch(:production, {}).permit(:documents_link_url, :documents_link_name)
      had_link = @production.documents_link?
      tab = helpers.production_edit_tab(@production, :documents)
      if @production.update(attrs)
        notice = if @production.documents_link? then "The shared folder has been saved."
        elsif had_link then "The shared folder link has been removed."
        else "There's no shared folder to save."
        end
        redirect_to edit_manage_production_path(@production, tab: tab), notice: notice
      else
        alert = if @production.errors[:documents_link_url].any?
          "That link isn't from Google Drive, Dropbox, or OneDrive. Copy the folder's share link from one of them and try again."
        else
          "The folder's name can be at most 100 characters."
        end
        # Said in the Shared folder card itself, with what was typed kept in
        # the boxes: the settings page shows no alerts at its top.
        flash[:documents_link_error] = alert
        flash[:documents_link_attempt] = attrs.to_h
        redirect_to edit_manage_production_path(@production, tab: tab)
      end
    end

    def update_public_key
      new_key = params[:production][:public_key]&.strip&.downcase

      if @production.update_public_key(new_key)
        redirect_to edit_manage_production_path(@production, tab: helpers.production_edit_tab(@production, :public_listing)),
                    notice: "Public profile URL updated successfully"
      else
        redirect_to edit_manage_production_path(@production, tab: helpers.production_edit_tab(@production, :public_listing)),
                    alert: @production.errors[:public_key].first || "Failed to update URL"
      end
    end

    def destroy
      return unless Current.organization && Current.user

      session[:current_production_id_for_organization]["#{Current.user&.id}_#{Current.organization&.id}"] = nil
      # Unlink referencing contract payments before the shows cascade —
      # contract_payments.show_id has an FK that blocks deleting a referenced
      # show, and the ShowFinancials cascade re-links a payment to the very
      # show being deleted (see Show.without_contract_payment_sync). The
      # contracts themselves are dependent: :nullify and survive with their
      # payment history.
      show_ids = @production.shows.pluck(:id)
      ContractPayment.where(show_id: show_ids).update_all(show_id: nil) if show_ids.any?
      Show.without_contract_payment_sync { @production.destroy! }
      redirect_to manage_productions_path, notice: "Production was successfully deleted", status: :see_other and return
    end

    # Archiving hides a production from every list and picker (see
    # User#accessible_productions) without deleting anything. The production
    # stays openable by URL for managers, and comes back with unarchive.
    def archive
      @production.archive!
      forget_production_in_session(@production)
      redirect_to manage_productions_path,
                  notice: "#{@production.name} archived. Find it under Archived to bring it back.",
                  status: :see_other
    end

    def unarchive
      @production.unarchive!
      redirect_to manage_productions_path, notice: "#{@production.name} is back.", status: :see_other
    end

    # Production Team Management Actions
    # Adds someone to the production team (ProductionTeamAdder): a CocoScout
    # user picked from the search, or an email, invited when nobody has it.
    def add_team_member
      role = params[:role]
      unless %w[manager viewer].include?(role)
        redirect_to edit_manage_production_path(@production, tab: 3), alert: "Role is required" and return
      end

      # A user picked from the global search is a legit cross-org add; the
      # adder logs it, and never echoes their email back (no id→email oracle).
      user = User.find(params[:user_id]) if params[:user_id].present? # rubocop:disable CocoScout/UnscopedFind -- intentional cross-org add from global search; audit-logged by ProductionTeamAdder
      if user.nil? && params[:email].blank?
        redirect_to edit_manage_production_path(@production, tab: 3), alert: "Email is required" and return
      end

      result = ProductionTeamAdder.add!(@production, role: role, by: Current.user, user: user, email: params[:email])
      case result.outcome
      when :added
        redirect_to edit_manage_production_path(@production, tab: 3), notice: "#{result.name} added to production team"
      when :already
        redirect_to edit_manage_production_path(@production, tab: 3), alert: "#{result.name} already has access to this production"
      when :invited
        redirect_to edit_manage_production_path(@production, tab: 3), notice: "Invitation sent to #{result.name}"
      else
        redirect_to edit_manage_production_path(@production, tab: 3), alert: "An invitation has already been sent to #{result.name}"
      end
    rescue ActiveRecord::RecordInvalid => e
      redirect_to edit_manage_production_path(@production, tab: 3),
                  alert: "Could not add team member: #{e.message}"
    end

    # A person's tile on the Production team tab: their role here and whether
    # this production notifies them, saved together. Anyone on the team list
    # can be saved: the production's own team, and the organization's owner
    # and managers, whose role isn't this production's to change.
    def update_team_permission
      team_ids = ProductionNotificationSetting.team_user_ids(@production).to_a
      user = User.where(id: team_ids).find_by(id: params[:user_id])
      unless user
        redirect_to edit_manage_production_path(@production, tab: 3), alert: "That person isn't on this production's team" and return
      end

      permission = ProductionPermission.find_by(user: user, production: @production)
      if permission && params[:role].present?
        unless %w[manager viewer].include?(params[:role]) && permission.update(role: params[:role])
          redirect_to edit_manage_production_path(@production, tab: 3), alert: "Could not update permission" and return
        end
      end

      if params.key?(:notifications)
        ProductionNotificationSetting.find_or_initialize_by(user: user, production: @production)
                                     .update!(enabled: params[:notifications] == "1")
      end

      redirect_to edit_manage_production_path(@production, tab: 3),
                  notice: "Saved for #{user.person&.name || user.email_address}"
    end

    def remove_team_member
      user = Current.organization.users.find_by(id: params[:user_id])
      permission = ProductionPermission.find_by(user: user, production: @production)

      if permission&.destroy
        ProductionNotificationSetting.find_by(user: user, production: @production)&.destroy
        redirect_to edit_manage_production_path(@production, tab: 3),
                    notice: "#{user.person&.name || user.email_address} removed from production team"
      else
        redirect_to edit_manage_production_path(@production, tab: 3),
                    alert: "Could not remove team member"
      end
    end

    def revoke_production_invite
      invite = @production.team_invitations.find_by(id: params[:invite_id])

      if invite&.destroy
        redirect_to edit_manage_production_path(@production, tab: 3),
                    notice: "Invitation to #{invite.email} has been revoked"
      else
        redirect_to edit_manage_production_path(@production, tab: 3),
                    alert: "Could not revoke invitation"
      end
    end

    # Performer agreements are Pro: the roster and the send button live behind
    # the plan the same way update_pay does for performer pay.
    def agreement_status
      unless Current.organization.feature_available?(:agreements)
        redirect_to edit_manage_production_path(@production, tab: helpers.production_edit_tab(@production, :agreement)),
                    alert: "Performer agreements are part of CocoScout Pro."
        return
      end

      return redirect_to edit_manage_production_path(@production), alert: "No agreement configured for this production" unless @production.agreement_template.present?

      @stats = @production.agreement_signature_stats
      @roster = @production.agreement_roster
      @roster_counts = @production.agreement_roster_counts
    end

    # Send (or re-send) the agreement request. Defaults to everyone who hasn't
    # signed; pass person_id to target a single performer. Delivery + roster
    # tracking both go through AgreementRequestService.
    def send_agreement_reminders
      unless Current.organization.feature_available?(:agreements)
        redirect_to edit_manage_production_path(@production, tab: helpers.production_edit_tab(@production, :agreement)),
                    alert: "Performer agreements are part of CocoScout Pro."
        return
      end

      return redirect_to edit_manage_production_path(@production), alert: "No agreement configured" unless @production.agreement_template.present?

      recipients = if params[:person_id].present?
        @production.people_without_agreement_signature.where(id: params[:person_id])
      else
        @production.people_without_agreement_signature
      end

      if recipients.empty?
        redirect_to agreement_status_manage_production_path(@production), notice: "Everyone has already signed the agreement!"
        return
      end

      count = AgreementRequestService.send_to(
        production: @production,
        people: recipients.to_a,
        sent_by: Current.user
      )

      redirect_to agreement_status_manage_production_path(@production),
                  notice: "Agreement sent to #{count} #{'performer'.pluralize(count)}."
    end

    private

    # The Pay tab sits after Public Listing (index 6) on the edit page's tab strip.
    def pay_tab_index
      helpers.production_edit_tab(@production, :pay)
    end

    # Where a pay change goes back to: the page that posted it (a /manage path
    # in return_to — the production's payouts page, say) or the Pay tab.
    def pay_return_path
      candidate = params[:return_to].to_s
      candidate.start_with?("/manage/") ? candidate : edit_manage_production_path(@production, tab: pay_tab_index)
    end

    # Use callbacks to share common setup or constraints between actions.
    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end

      @production = Current.organization.productions.find_by(id: params[:id])
      unless @production
        redirect_to manage_productions_path, alert: "Not authorized or not found" and return
      end

      sync_current_production(@production)
    end

    # Drop the production from the user's current selection when it's the one
    # just archived, so the sidebar doesn't stay in production mode for it.
    def forget_production_in_session(production)
      selections = session[:current_production_id_for_organization]
      return unless selections.is_a?(Hash)

      key = "#{Current.user&.id}_#{Current.organization&.id}"
      selections[key] = nil if selections[key].to_i == production.id
    end

    def set_production_in_session
      return unless Current.organization && Current.user

      # Make sure we have the sessions hash set for production IDs
      session[:current_production_id_for_organization] ||= {}

      # Store the current one
      previous_production_id = session[:current_production_id_for_organization]&.dig("#{Current.user&.id}_#{Current.organization&.id}")

      # Set the new one
      session[:current_production_id_for_organization]["#{Current.user&.id}_#{Current.organization&.id}"] =
        @production.id

      # If the production changed, redirect to the manage home so the left nav resets
      return unless previous_production_id != @production.id

      redirect_to manage_path and return
    end

    # Only allow a list of trusted parameters through.
    # Note: cast_talent_pool_ids and show_upcoming_event_types are processed
    # before this method is called to convert arrays to JSON strings
    def production_params
      permitted = %i[name tagline logo description notes contact_email public_key public_profile_enabled content_note_text
                     show_cast_members show_upcoming_events show_upcoming_events_mode
                     show_upcoming_event_types cast_talent_pool_ids
                     auto_create_event_pages auto_create_event_pages_mode event_visibility_overrides]
      # Performer agreements are Pro: the settings that turn them on (and the
      # auto-send that fires on every talent-pool add) only get through on Pro,
      # and only from the organization's managers.
      if Current.organization&.feature_available?(:agreements) &&
         (Current.user&.superadmin? || Current.organization.manageable_by?(Current.user))
        permitted += %i[agreement_template_id agreement_required agreement_auto_send]
      end
      attrs = params.require(:production).permit(*permitted, content_note_keys: []).merge(organization_id: Current.organization&.id)
      # One of this org's templates: a raw id attached another org's agreement.
      if attrs[:agreement_template_id].present?
        attrs[:agreement_template_id] = Current.organization.agreement_templates.find(attrs[:agreement_template_id]).id
      end
      attrs
    end

    # Convert event_visibility checkboxes to JSON stored in event_visibility_overrides
    def process_event_visibility_params
      return unless params[:production][:event_visibility].present?

      visibility_overrides = {}
      EventTypes.config.each_key do |event_type|
        # Checkbox present = visible (true), absent = hidden (false)
        visibility_overrides[event_type] = params[:production][:event_visibility][event_type] == "1"
      end

      params[:production][:event_visibility_overrides] = visibility_overrides.to_json
    end

    # Convert cast_talent_pool_ids array to JSON
    # When "all" is selected, clear any specific pool selections
    # When switching to "specific" mode for first time, initialize with all talent pool ids
    def process_cast_talent_pool_ids_params
      if params[:cast_pool_selection] == "all"
        params[:production][:cast_talent_pool_ids] = nil
        return
      end

      # When switching to "specific" mode, check if we need to initialize defaults
      if params[:cast_pool_selection] == "specific"
        # If checkboxes section was NOT rendered (first time switching to specific mode),
        # the key won't exist. If it exists (even as empty array with just ""), the section was rendered.
        checkboxes_were_rendered = params[:production].key?(:cast_talent_pool_ids)

        if !checkboxes_were_rendered && @production.parsed_cast_talent_pool_ids.empty?
          # First time switching to specific mode - initialize with talent pool id
          talent_pool = @production.talent_pool
          if talent_pool
            params[:production][:cast_talent_pool_ids] = [ talent_pool.id ].to_json
          end
          return
        end
      end

      return unless params[:production].key?(:cast_talent_pool_ids)

      pool_ids = params[:production][:cast_talent_pool_ids]
      # Filter out empty strings and convert to integers
      pool_ids = pool_ids.reject(&:blank?).map(&:to_i) if pool_ids.is_a?(Array)
      params[:production][:cast_talent_pool_ids] = pool_ids.present? ? pool_ids.to_json : "[]"
    end

    # Convert show_upcoming_event_types array to JSON
    # When "all" is selected, clear any specific event type selections
    # When switching to "specific" mode for first time, initialize with defaults
    def process_show_upcoming_event_types_params
      mode = params.dig(:production, :show_upcoming_events_mode)

      if mode == "all"
        params[:production][:show_upcoming_event_types] = nil
        return
      end

      # When switching to "specific" mode, check if we need to initialize defaults
      if mode == "specific"
        event_types = params[:production][:show_upcoming_event_types]

        # If checkboxes section was NOT rendered (first time switching to specific mode),
        # the key won't exist. If it exists (even as empty array with just ""), the section was rendered.
        checkboxes_were_rendered = params[:production].key?(:show_upcoming_event_types)

        if !checkboxes_were_rendered && @production.show_upcoming_event_types.blank?
          # First time switching to specific mode - initialize with defaults
          defaults = EventTypes.config.select { |_, config| config["public_visible_default"] }.keys
          params[:production][:show_upcoming_event_types] = defaults.to_json if defaults.any?
          return
        end

        # Checkboxes were rendered - process the submitted values
        if checkboxes_were_rendered
          event_types = event_types.reject(&:blank?) if event_types.is_a?(Array)
          params[:production][:show_upcoming_event_types] = event_types.present? ? event_types.to_json : "[]"
        end
      end
    end
  end
end
