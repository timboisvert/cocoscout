# frozen_string_literal: true

module Manage
  class VacanciesController < Manage::ManageController
    before_action :set_production
    before_action :check_production_access
    before_action :set_vacancy, only: %i[show people send_invitations cancel reclaim]
    # Production team viewers look; managers change things (Tim, 2026-10-17).
    before_action :ensure_user_is_manager, except: %i[show]

    def show
      # Several acts one person gave up in a show are sent out together
      # (RoleVacancy#act_set; Tim, 2026-12-12): this page lists every one,
      # asks whether different people may take different acts or one person
      # takes all of them, and each invitation covers every open one. The
      # ones someone already took are listed beside them.
      @set = @vacancy.act_set
      @several = @vacancy.several?
      @together = @vacancy.together?
      @filled_siblings = @vacancy.active? ? @vacancy.filled_siblings : []
      @lineup_numbers = @vacancy.show.act_based? ? Role.lineup_numbers_for(@vacancy.show.available_roles.to_a) : {}
      @invitations = RoleVacancyInvitation.where(role_vacancy_id: @set.map(&:id) + @filled_siblings.map(&:id))
                                          .includes(:person, role_vacancy: :role).order(created_at: :desc)
      @invitation_template_key = invitation_template_key(@together)
      # This one is taken or closed, but others the same person gave up are
      # still open: the page points to them.
      @still_open = if !@vacancy.active? && @vacancy.vacated_by_id.present? && @vacancy.show.act_based?
        RoleVacancy.in_lineup_order(@vacancy.show, RoleVacancy.active.where(show_id: @vacancy.show_id, vacated_by_type: @vacancy.vacated_by_type, vacated_by_id: @vacancy.vacated_by_id).includes(:role).to_a)
      else
        []
      end

      @replacement = replacement
      @everyone = params[:everyone] == "1" || @several
      load_people

      # The message for each choice, so the page can show what they'll read
      keys = { "any" => VacancyTemplates::INVITE_ANY, "does" => VacancyTemplates::INVITE_KIND, "same" => "vacancy_invitation" }
      keys = keys.transform_values { "vacancy_invitation" } unless @replacement.act?
      keys = { "separately" => "vacancy_invitation_several", "together" => "vacancy_invitation_together" } if @several
      @invitation_drafts = keys.transform_values { |key| { subject: default_vacancy_email_subject(key), body: default_vacancy_email_body(key) } }
      first = @invitation_drafts.fetch(@several ? (@together ? "together" : "separately") : @replacement.rule)
      @vacancy_email_draft = EmailDraft.new(title: first[:subject], body: first[:body])
      @message_words = vacancy_email_template_vars.merge(recipient_name: "there", claim_url: "#")
    end

    # The list of who to invite again, for another choice of what can take
    # the spot
    def people
      @several = @vacancy.several?
      @replacement = replacement
      @everyone = params[:everyone] == "1" || @several
      load_people
      render partial: "manage/vacancies/people"
    end

    def send_invitations
      invite_mode = params[:invite_mode]

      # Several acts one person gave up: the manager's choice applies to every
      # open one, and each person invited is invited to all of them, with one
      # email (Tim, 2026-12-12). Different people may take different acts
      # unless the manager chose one person for all of them.
      acts = @vacancy.act_set
      if acts.size > 1
        together = params[:taken_together] == "1"
        RoleVacancy.where(id: acts.map(&:id)).update_all(taken_together: together, updated_at: Time.current)
        acts.each { |act| act.taken_together = together }
      end
      template_key = invitation_template_key(acts.size > 1 && together)
      # One spot: what can take it is kept, and it chooses the invitation
      if acts.size == 1
        taking = replacement
        if taking.rule == Replacement::DOES && taking.labels.empty?
          return redirect_to(manage_casting_vacancy_path(@production, @vacancy), alert: "Choose what they do.")
        end

        @vacancy.update!(take_rule: taking.rule, take_label_ids: taking.rule == Replacement::DOES ? taking.label_ids : [])
        template_key = taking.template_key
      end

      # Get email content from EmailDraft form fields (may contain {{placeholders}})
      email_draft_params = params[:email_draft] || {}
      email_subject_template = email_draft_params[:title].presence || default_vacancy_email_subject(template_key)
      email_body_template = email_draft_params[:body].to_s.presence || default_vacancy_email_body(template_key)

      # Interpolate template variables for this vacancy
      template_vars = vacancy_email_template_vars
      email_subject = email_subject_template.dup
      email_body = email_body_template.dup
      template_vars.each do |key, value|
        email_subject.gsub!(/\{\{\s*#{Regexp.escape(key.to_s)}\s*\}\}/, value.to_s)
        email_body.gsub!(/\{\{\s*#{Regexp.escape(key.to_s)}\s*\}\}/, value.to_s)
      end

      # IDs to exclude: already invited (to every one of the acts), already
      # cast in this show, or the person who vacated. On a show cast by acts,
      # someone already in the lineup can still be picked by name to cover an
      # act; only "everyone" leaves the lineup out (Tim, 2026-12-12).
      already_cast_ids = @vacancy.show.show_person_role_assignments
                                      .where(assignable_type: "Person")
                                      .pluck(:assignable_id)
      vacated_by_id = (@vacancy.vacated_by_id if @vacancy.vacated_by_type == "Person")
      not_invitable = (fully_invited_person_ids + [ vacated_by_id ].compact).uniq
      lineup_pickable = @vacancy.show.act_based?

      # Determine which people to invite based on mode
      person_ids = case invite_mode
      when "all"
        # All talent pool members (anyone can fill it)
        @production.cast_from_people
              .where.not(id: (not_invitable + already_cast_ids).uniq)
              .pluck(:id)
      else
        # "specific" mode or a role with a list - use member_ids from form
        # Parse member_ids which are in format "Person_123"
        member_ids = params[:member_ids] || []
        person_ids_from_form = []

        member_ids.each do |member_id|
          type, id = member_id.split("_", 2)
          if type == "Person"
            person_ids_from_form << id.to_i
          end
        end

        # Filter out excluded IDs and deduplicate
        person_ids_from_form.uniq - not_invitable - (lineup_pickable ? [] : already_cast_ids)
      end

      if person_ids.empty?
        redirect_to manage_casting_vacancy_path(@production, @vacancy),
                    alert: "Please select at least one cast member to invite."
        return
      end

      # Each person and the acts they aren't invited to yet.
      to_invite = Person.where(id: person_ids).includes(:user).to_a.filter_map do |person|
        open_to = acts.select { |act| act.can_invite?(person) }
        [ person, open_to ] if open_to.any?
      end

      # Get eligible people for invitations (to count for batch)
      eligible_people = to_invite.map(&:first).select do |person|
        person.user.nil? || person.user.notification_enabled?(:vacancy_invitations)
      end

      # Create email batch if sending to multiple recipients
      email_batch = nil
      if eligible_people.size > 1
        email_batch = EmailBatch.create!(
          user: Current.user,
          subject: email_subject || ContentTemplateService.render_subject("vacancy_invitation", { production_name: @production.name }),
          recipient_count: eligible_people.size,
          sent_at: Time.current
        )
      end

      invited_count = 0

      to_invite.each do |person, open_to|
        invitations = open_to.map do |act|
          act.invitations.create!(
            person: person,
            email_subject: email_subject,
            email_body: email_body
          )
        end

        # Send the invitation email if user has notifications enabled: one
        # for all the acts, whose link opens every one.
        if person.user.nil? || person.user.notification_enabled?(:vacancy_invitations)
          if acts.size > 1
            VacancyInvitationMailer.invitation_email(invitations.first, email_batch_id: email_batch&.id, vacancies: acts, template_key: template_key).deliver_later
          else
            VacancyInvitationMailer.invitation_email(invitations.first, email_batch_id: email_batch&.id).deliver_later
          end
        end

        invited_count += 1
      end

      # Mark the vacancy as finding replacement if we sent any invitations
      acts.each(&:mark_finding_replacement!) if invited_count > 0

      redirect_to manage_casting_vacancy_path(@production, @vacancy),
                  notice: "Invited #{invited_count} #{'person'.pluralize(invited_count)}."
    end

    def cancel
      @vacancy.mark_not_filling!(by: Current.user)
      redirect_to manage_production_path(@production),
                  notice: "Vacancy closed without filling."
    end

    def reclaim
      if @vacancy.reclaim!(by: Current.user)
        redirect_to manage_casting_show_cast_path(@production, @vacancy.show),
                    notice: "#{@vacancy.vacated_by&.name || 'Cast member'} has been put back as #{@vacancy.role.name}."
      else
        redirect_to manage_casting_vacancy_path(@production, @vacancy),
                    alert: "Unable to reclaim this vacancy. It may already be filled or cancelled."
      end
    end

    private

    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end
      @production = Current.organization.productions.find(params[:production_id])
      sync_current_production(@production)
    end

    def set_vacancy
      @vacancy = RoleVacancy.joins(:show)
                            .includes(:role)
                            .where(shows: { production_id: @production.id })
                            .find(params[:id])
    end

    # Which invitation goes: one act's, or for several acts, the words for
    # different people taking different ones or for one person taking all.
    # The keys spelled out for communications:validate.
    def replacement
      Replacement.new(@vacancy, rule: params[:take].presence, label_ids: (Array(params[:take_label_id]) if params.key?(:take_label_id)))
    end

    # Who the choice makes worth inviting: nobody already invited, not the
    # person who dropped out, and nobody already in the cast (on a night of
    # acts someone can do a second one). Available people first, then whoever
    # was cast most recently.
    def load_people
      show = @vacancy.show
      pool = @everyone ? @production.cast_from_people : Person.where(id: @replacement.people.map(&:id))
      @in_show = show.show_person_role_assignments.where(assignable_type: "Person").pluck(:assignable_id).to_set
      out = fully_invited_person_ids + [ (@vacancy.vacated_by_id if @vacancy.vacated_by_type == "Person") ].compact
      out += @in_show.to_a unless show.act_based?
      people = pool.where.not(id: out.uniq).includes(profile_headshots: { image_attachment: :blob }).to_a
      @availability = ShowAvailability.where(show_id: show.id, available_entity_type: "Person", available_entity_id: people.map(&:id))
                                      .to_h { |one| [ one.available_entity_id, one.status.to_s ] }
      @does = CastingLabels.new(Current.organization).names_by_person(people, CastingLabel::DOES)
      @past = CastingHistory.new(Current.organization, people.map(&:id))
      rank = { "available" => 0, "unavailable" => 2 }
      @people = people.sort_by { |person| [ rank.fetch(@availability[person.id], 1), -@past.for(person).last_on.to_i, person.name.downcase ] }
    end

    def invitation_template_key(together)
      return "vacancy_invitation" unless @vacancy.several?

      together ? "vacancy_invitation_together" : "vacancy_invitation_several"
    end

    def default_vacancy_email_subject(key = "vacancy_invitation")
      template = ContentTemplate.active.find_by(key: key)
      template&.subject || "You're invited to fill a role"
    end

    def default_vacancy_email_body(key = "vacancy_invitation")
      template = ContentTemplate.active.find_by(key: key)
      template&.body || ""
    end

    # The people already invited to every open act this page sends out (for
    # one act, to that act). Someone invited to some of them can still be
    # invited to the rest.
    def fully_invited_person_ids
      acts = @vacancy.act_set
      RoleVacancyInvitation.where(role_vacancy_id: acts.map(&:id)).group(:person_id)
                           .having("COUNT(DISTINCT role_vacancy_id) = ?", acts.size).pluck(:person_id)
    end

    def linked_vacancy?
      @vacancy.show.linked? && @vacancy.show.event_linkage.shows.count > 1
    end

    def vacancy_email_template_vars
      show = @vacancy.show
      shows = if linked_vacancy?
                show.event_linkage.shows.order(:date_and_time).to_a
      else
                [ show ]
      end

      shows_text = shows.map do |s|
        "#{s.date_and_time.strftime("%A, %B %d at %l:%M %p").strip} - #{s.display_name}"
      end.join("<br>")

      acts = @vacancy.act_set
      several = acts.size > 1 ? { how_many: RoleVacancy.how_many(show, acts), names: RoleVacancy.names(show, acts) } : {}

      {
        production_name: @production.name,
        role_name: @vacancy.role.name,
        shows_list: shows_text,
        show_date: show.date_and_time.strftime("%B %-d at %-I:%M %p"),
        event_name: show.display_name,
        show_name: show.display_name,
        spot_date: @vacancy.show.date_and_time.strftime("%A, %B %-d, at %-l:%M %p"),
        spot: replacement.spot_words,
        show_info: "#{show.date_and_time.strftime("%A, %B %d at %l:%M %p").strip} - #{show.display_name}"
      }.merge(several)
    end
  end
end
