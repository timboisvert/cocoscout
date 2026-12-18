# frozen_string_literal: true

module Manage
  class PeopleController < Manage::ManageController
    include TalentPoolAccess

    before_action :set_person, only: %i[show update update_availability availability_modal history card]
    before_action :ensure_user_is_global_manager, except: %i[show availability_modal history card]

    def show
      @profile_headshots = @person.profile_headshots.reorder(is_primary: :desc, position: :asc, id: :asc)
      @profile_resumes = @person.profile_resumes.order(is_primary: :desc, position: :asc)
      @profile_videos = @person.profile_videos.order(:position)
      @profile_skills = @person.profile_skills.order(:category, :skill_name)
      @performance_sections = @person.performance_sections.includes(:performance_credits).order(:position)
      @training_credits = @person.training_credits.order(:position)
      @socials = @person.socials
      @recent_history_entry = PersonHistoryFeed.new(@person, organization: Current.organization).most_recent
      load_casting_labels if can_set_labels? && Current.organization.people.exists?(@person.id)
    end

    # The profile card: this person at a glance, for whoever can open their
    # page. It opens in a sheet from their name or headshot (profile_card_controller).
    def card
      render partial: "manage/people/card", locals: { card: ProfileCard.new(@person, organization: Current.organization) }
    end

    # Paginated JSON feed of a person's activity (used by the History modal).
    def history
      before = params[:before].present? ? Time.zone.parse(params[:before]) : nil
      limit = (params[:limit].presence || 20).to_i.clamp(1, 50)
      entries = PersonHistoryFeed.new(@person, organization: Current.organization).page(limit: limit + 1, before: before)
      has_more = entries.size > limit
      entries = entries.first(limit)

      html = render_to_string(partial: "manage/people/history_entry",
                              collection: entries,
                              as: :entry,
                              formats: [ :html ])
      next_before = entries.last&.occurred_at&.iso8601
      render json: { html: html, next_before: next_before, has_more: has_more }
    end

    def new
      @person = Person.new
      load_talent_pools
    end

    def create
      email = person_params[:email]&.strip&.downcase

      # Check if specific profile IDs were selected
      selected_profile_ids = params[:selected_profile_ids]&.reject(&:blank?)&.map(&:to_i) || []

      if selected_profile_ids.any?
        # Inviting specific selected profiles
        invite_selected_profiles(selected_profile_ids)
      else
        # Check if a user with this email already exists (by login email)
        existing_user = User.find_by(email_address: email)

        if existing_user
          # User exists - invite their profile (don't auto-add, require acceptance)
          existing_person = existing_user.person
          if existing_person.organizations.include?(Current.organization)
            redirect_to [ :manage, existing_person ],
                        notice: "#{existing_person.name} is already a member of #{Current.organization.name}"
          else
            invite_single_profile(existing_person)
          end
        else
          # Check if any profiles exist with this email
          existing_profiles = Person.where(email: email)

          if existing_profiles.count > 1
            # Multiple profiles with same email - need user to select which ones
            @person = Person.new(person_params)
            @multiple_profiles = existing_profiles
            load_talent_pools
            render :new, status: :unprocessable_content
          elsif existing_profiles.count == 1
            # Single profile exists - use it
            existing_person = existing_profiles.first
            invite_single_profile(existing_person)
          else
            # No existing profiles - create new person and user
            create_new_person_and_invite
          end
        end
      end
    end

    # AJAX endpoint to search for people to invite
    def search_for_invite
      q = params[:q].to_s.strip

      # In "link" mode (e.g. picking a contractor's associated person) an existing
      # org member is a valid choice, so they render as selectable rather than
      # a dead-end "Already a member" row.
      selectable_members = params[:mode] == "link"

      if q.blank? || q.length < 2
        render partial: "manage/people/invite_search_results",
               locals: {
                 org_members: [],
                 global_people: [],
                 query: q,
                 show_invite: false,
                 selectable_members: selectable_members
               }
        return
      end

      # Search within organization (people only)
      org_people = Current.organization.people.where(
        "LOWER(name) LIKE LOWER(:q) OR LOWER(email) LIKE LOWER(:q) OR LOWER(public_key) LIKE LOWER(:q)",
        q: "%#{q}%"
      ).limit(10).to_a

      # Search globally in CocoScout (people not in this org): by name, profile
      # key or exact email, never part of an email (PersonSearch).
      org_person_ids = Current.organization.people.pluck(:id)
      global_people = PersonSearch.outside(q).where.not(id: org_person_ids).limit(10).to_a

      # Determine if we should show invite option
      # Show invite if query looks like an email and we didn't find exact matches
      show_invite = q.include?("@") && org_people.none? { |m| m.email&.downcase == q.downcase } &&
                   global_people.none? { |p| p.email&.downcase == q.downcase }

      render partial: "manage/people/invite_search_results",
             locals: {
               org_members: org_people,
               global_people: global_people,
               query: q,
               show_invite: show_invite,
               selectable_members: selectable_members
             }
    end

    private

    # What the team says they do and are good for (CastingLabels).
    def load_casting_labels
      labels = CastingLabels.new(Current.organization)
      @casting_labels = { "What they do" => CastingLabel::DOES, "Good for" => CastingLabel::GOOD_FOR }
                        .transform_values { |kind| labels.names_by_person([ @person.id ], kind)[@person.id] || [] }
    end

    def selected_talent_pool
      return nil if params[:invite_to_pool] == "no"
      return nil if params[:talent_pool_id].blank?

      # Verify the talent pool belongs to this organization
      Current.organization.talent_pools.in_use.where(fills_itself: false).find_by(id: params[:talent_pool_id])
    end

    def invite_selected_profiles(profile_ids)
      # Someone picked from outside the organization arrives without the email
      # (the picker hides it); they're invited at their own address.
      email = person_params[:email]&.strip&.downcase
      profiles = Person.where(id: profile_ids) # rubocop:disable CocoScout/UnscopedFind -- invite flow: the invitation goes to the person's own address
      profiles = profiles.where(email: email) if email.present?
      talent_pool = selected_talent_pool
      invitation_subject = params[:invitation_subject]
      invitation_body = params[:invitation_body]

      invited_names = []

      profiles.each do |person|
        # Note: We don't add the person to the organization here.
        # They will be added when they accept the invitation.

        # Create user if needed
        if person.user.nil?
          user = User.create_unclaimed!(email_address: person.email)
          person.update!(user: user)
        end

        # Create and send invitation
        person_invitation = PersonInvitation.create!(
          email: person.email,
          organization: Current.organization,
          talent_pool: talent_pool
        )
        Manage::PersonMailer.person_invitation(person_invitation, subject: invitation_subject, body: invitation_body).deliver_later

        invited_names << person.name
      end

      if invited_names.count == 1
        redirect_to new_manage_person_path, notice: "Invitation sent to #{invited_names.first}"
      else
        redirect_to new_manage_person_path, notice: "Invitations sent to #{invited_names.to_sentence}"
      end
    end

    def invite_single_profile(person)
      # Validate email before proceeding
      unless person.email.present? && person.email.match?(URI::MailTo::EMAIL_REGEXP)
        redirect_to [ :manage, person ], alert: "Cannot send invitation: #{person.email.presence || 'No email'} is not a valid email address"
        return
      end

      # Note: We don't add the person to the organization here.
      # They will be added when they accept the invitation.

      if person.user.nil?
        user = User.new_unclaimed(email_address: person.email)
        unless user.save
          redirect_to [ :manage, person ], alert: "Cannot create user account: #{user.errors.full_messages.join(', ')}"
          return
        end
        person.update!(user: user)
      end

      talent_pool = selected_talent_pool

      person_invitation = PersonInvitation.create!(
        email: person.email,
        organization: Current.organization,
        talent_pool: talent_pool
      )
      invitation_subject = params[:invitation_subject]
      invitation_body = params[:invitation_body]
      Manage::PersonMailer.person_invitation(person_invitation, subject: invitation_subject, body: invitation_body).deliver_later

      redirect_to new_manage_person_path,
                  notice: "Invitation sent to #{person.name}"
    end

    def create_new_person_and_invite
      @person = Person.new(person_params)

      if @person.save
        # Note: We don't add the person to the organization here.
        # They will be added when they accept the invitation.

        user = User.create_unclaimed!(email_address: @person.email)
        @person.update!(user: user)

        talent_pool = selected_talent_pool

        person_invitation = PersonInvitation.create!(
          email: @person.email,
          organization: Current.organization,
          talent_pool: talent_pool
        )
        invitation_subject = params[:invitation_subject]
        invitation_body = params[:invitation_body]
        Manage::PersonMailer.person_invitation(person_invitation, subject: invitation_subject, body: invitation_body).deliver_later

        redirect_to new_manage_person_path, notice: "Invitation sent to #{@person.name}"
      else
        load_talent_pools
        render :new, status: :unprocessable_content
      end
    end

    public

    def update
      if @person.update(person_params)
        redirect_to [ :manage, @person ], notice: "Person was successfully updated", status: :see_other
      else
        render :edit, status: :unprocessable_content
      end
    end

    def update_availability
      # Update availabilities for each show
      updated_count = 0
      last_status = nil
      current_status_for_response = nil
      params.each do |key, value|
        next unless key.start_with?("availability_") && key != "availability"

        show_id = key.split("_").last.to_i
        next if show_id.zero?

        # Org-scoped: a bare find wrote availability onto any org's show.
        show = Show.joins(:production).where(productions: { organization_id: Current.organization.id }).find_by(id: show_id)
        next unless show

        availability = @person.show_availabilities.find_or_initialize_by(show: show)

        # Only update if the status has changed
        new_status = value
        current_status = if availability.available?
                           "available"
        elsif availability.unavailable?
                           "unavailable"
        end

        # Track current status for response when no change is made
        current_status_for_response ||= current_status || new_status

        next unless new_status != current_status

        case new_status
        when "available"
          availability.available!
        when "unavailable"
          availability.unavailable!
        end

        availability.save
        updated_count += 1
        last_status = new_status
      end

      respond_to do |format|
        format.json do
          # Always return the current status - don't error if no changes made
          render json: { status: last_status || current_status_for_response }
        end
        format.html do
          if updated_count.positive?
            redirect_to manage_person_path(@person, tab: 2),
                        notice: "Availability updated for #{updated_count} #{'show'.pluralize(updated_count)}"
          else
            redirect_to manage_person_path(@person, tab: 2), alert: "No availability changes were made"
          end
        end
      end
    end

    # Returns HTML for member availability modal
    def availability_modal
      # Every coming show of the productions here that cast from them
      production_ids = Current.organization.productions.where(id: CastFrom.production_ids([ @person.id ])).ids

      @shows = Show.where(production_id: production_ids, canceled: false)
                   .where("date_and_time >= ?", Time.current)
                   .includes(:production, :location)
                   .order(:date_and_time)

      # Build a hash of availabilities: { show_id => show_availability }
      @availabilities = {}
      @person.show_availabilities.where(show: @shows).each do |availability|
        @availabilities[availability.show_id] = availability
      end

      render partial: "manage/people/availability_modal", locals: {
        member: @person,
        shows: @shows,
        availabilities: @availabilities,
        current_production_id: params[:production_id].to_s
      }
    end

    def remove_from_organization
      @person = Current.organization.people.find(params[:id])
      org = Current.organization

      ActiveRecord::Base.transaction do
        # Remove the person from the organization
        org.people.delete(@person)

        # Also remove them from the org's talent pools and any upcoming casting —
        # org membership and pool membership are separate tables, so without this
        # the person is stranded in the pools with no org link (an orphaned member
        # that then breaks org-scoped lookups like their profile and pool removal).
        TalentPoolMembership.where(member: @person, talent_pool_id: org.talent_pools.select(:id)).destroy_all
        CastingLabels.new(org).forget!(@person)

        ShowPersonRoleAssignment.joins(:show)
                                .where(shows: { production_id: org.productions.select(:id) })
                                .where(assignable_type: "Person", assignable_id: @person.id)
                                .where("shows.date_and_time >= ?", Time.current)
                                .destroy_all

        # If the person has a user account, clean up their roles and permissions
        if @person.user
          @person.user.organization_roles.where(organization: org).destroy_all
          @person.user.production_permissions.where(production_id: org.productions.pluck(:id)).destroy_all
        end
      end

      redirect_to manage_people_path, notice: "#{@person.name} was removed from #{org.name}",
                                      status: :see_other
    end

    private

    # Use callbacks to share common setup or constraints between actions.
    def set_person
      id = params.expect(:id)
      # Resolve a person connected to this org — normally via org membership, but
      # also via one of the org's talent pools, so an orphaned pool member (in a
      # pool but no longer in org.people) still resolves instead of 404ing.
      @person = Current.organization.people.find_by(id: id) || org_pooled_person(id)
      raise ActiveRecord::RecordNotFound, "Couldn't find Person #{id}" unless @person
    end

    def org_pooled_person(id)
      Person.where(id: TalentPoolMembership.where(member_type: "Person", talent_pool_id: Current.organization.talent_pools.select(:id)).select(:member_id))
            .find_by(id: id)
    end

    # Only allow a list of trusted parameters through.
    def person_params
      params.require(:person).permit(
        :name, :email, :pronouns, :resume, :headshot,
        socials_attributes: %i[id platform handle name _destroy]
      )
    end

    # The pools someone can be invited into: the ones put together by hand,
    # the organization's first, then each production's own with people in it.
    def load_talent_pools
      across = Current.organization.talent_pools.across_productions.where(fills_itself: false).order(Arel.sql("lower(talent_pools.name)")).to_a
      own = Current.organization.talent_pools.in_use.where.not(production_id: nil).where(id: TalentPoolMembership.select(:talent_pool_id))
                   .includes(:production).to_a.sort_by { |pool| pool.display_name.downcase }
      @talent_pools = across + own
      @talent_pool_options = @talent_pools.map { |pool| { pool: pool, display_name: pool.display_name } }
    end
  end
end
