# frozen_string_literal: true

module My
  # Sending an audition request (1.5.3, Tim's drawings P-audition and
  # P-audition-choice): one page in the public pages' frame. The form starts
  # with who is sending it, then what the audition asks for by how people
  # audition (AuditionCycle#auditions_by: their request is enough, a video,
  # the sessions they can make, their choice of the two, or a session they
  # book), then "What do you do?", the dates they can perform, and the
  # organization's questions.
  class SubmitAuditionRequestController < ApplicationController
    # Raised when a session someone books filled up between page load and submit.
    SlotFull = Class.new(StandardError)

    allow_unauthenticated_access only: %i[entry inactive]

    skip_before_action :show_my_sidebar

    before_action :get_audition_cycle_and_questions
    before_action :ensure_user_is_signed_in, only: %i[form submitform success]
    before_action :ensure_audition_cycle_is_open, only: %i[entry form submitform]

    layout :audition_layout

    def entry
      if authenticated?
        redirect_to my_submit_audition_request_form_path(token: @audition_cycle.token), status: :see_other
        return
      end

      @user = User.new
      session[:return_to] = my_submit_audition_request_form_path(token: @audition_cycle.token)
    end

    # ?preview=1 from the manager's "Preview the form": the form exactly as a
    # performer sees it, whether or not it's open and whether or not they've
    # sent a request themselves, with nothing sent (the button is off).
    def form
      @preview = preview?
      @requestable = get_requestable_entity
      @audition_request = (!@preview && @audition_cycle.audition_requests.find_by(requestable: @requestable)) ||
                          AuditionRequest.new(audition_cycle: @audition_cycle)
      @answers = {}
      @questions.each do |question|
        @answers[question.id.to_s] = @audition_request.answers.find { |a| a.question_id == question.id }&.value.to_s
      end
      load_form_pieces
    end

    def submitform
      if params[:preview].present?
        redirect_to my_submit_audition_request_form_path(token: @audition_cycle.token, preview: 1), status: :see_other
        return
      end

      @requestable = get_requestable_entity
      organization = @audition_cycle.organization
      @requestable.organizations << organization unless @requestable.organizations.include?(organization)

      @audition_request = @audition_cycle.audition_requests.find_by(requestable: @requestable) ||
                          AuditionRequest.new(requestable: @requestable, audition_cycle: @audition_cycle)
      read_answers
      attach_uploaded_files
      @audition_request.assign_attributes(audition_request_params) if params[:audition_request].present?

      load_form_pieces
      @problems = problems_before_saving
      @problems << "Please add the link to your video." if !@audition_request.valid? && @audition_request.errors[:video_url].any?
      if @problems.any? || @audition_request.errors.any?
        render :form, status: :unprocessable_content
        return
      end

      is_new_request = @audition_request.new_record?
      AuditionRequest.transaction do
        @audition_request.answers.each { |answer| answer.save! if answer.persisted? && (answer.changed? || answer.attachment_changes.any?) }
        @audition_request.save!
        save_what_they_do
        save_show_availability
        save_session_availability
        book_session!(@audition_request) if @audition_cycle.auditions_by_self_booked?
      end

      # A person's private access need for this audition (accessibility plan
      # §3), kept only for the team. An organization's own audition has no
      # production, so the need is the audition's alone.
      if params[:access_need].present?
        AccessNeed.record!(person: @requestable, production: @audition_cycle.production, audition_cycle: @audition_cycle,
                           needed: params.dig(:access_need, :needed) == "1", note: params.dig(:access_need, :note))
      end

      AuditionRequestNotificationJob.perform_later(@audition_request.id) if is_new_request

      redirect_to my_submit_audition_request_success_path(token: @audition_cycle.token), status: :see_other
    rescue SlotFull
      @audition_request.auditions.reset if @audition_request.persisted?
      @problems = [ "That time just filled up. Please choose another." ]
      load_form_pieces
      render :form, status: :unprocessable_content
    end

    def success
      @requestable = get_requestable_entity
      @audition_request = @audition_cycle.audition_requests.find_by(requestable: @requestable)
      return redirect_to(my_submit_audition_request_form_path(token: @audition_cycle.token)) unless @audition_request

      @current_booking = existing_booking if @audition_cycle.auditions_by_self_booked?
    end

    def inactive
      return unless @audition_cycle.accepting_requests? && params[:force].blank?

      redirect_to submit_audition_request_path(token: @audition_cycle.token), status: :see_other
    end

    private

    # Only for someone who manages the audition: a production's team, or for
    # an organization's own audition its managers and the roles that give
    # them sign-ups. For anyone else ?preview is ignored.
    def preview?
      return false if params[:preview].blank? || Current.user.nil?

      # Asked of the audition's own organization, not Current.organization:
      # a performer's pages may have another organization chosen.
      organization = @audition_cycle.organization
      return true if organization.manageable_by?(Current.user) || OrganizationAccess.allows?(Current.user, organization, "signups")
      return false unless @production

      Current.user.production_permissions.exists?(production_id: @production.id) ||
        Current.user.productions_with_reviewer_access.exists?(id: @production.id)
    end

    def audition_layout
      action_name == "entry" ? resolve_layout : "public_form"
    end

    def get_audition_cycle_and_questions
      @audition_cycle = AuditionCycle.find_by(token: params[:token].to_s.upcase)
      if @audition_cycle.nil?
        redirect_to root_path, alert: "That audition link isn't right."
        return
      end

      @questions = @audition_cycle.questions.includes(:question_options).order(:position)
      @production = @audition_cycle.production
      @public_form_organization = @audition_cycle.organization
      # Session times on the page are the organization's, not the server's.
      use_time_zone_of(@public_form_organization)
    end

    def ensure_audition_cycle_is_open
      return if @audition_cycle.accepting_requests? || (action_name == "form" && preview?)

      redirect_to my_submit_audition_request_inactive_path(token: @audition_cycle.token), status: :see_other
    end

    def ensure_user_is_signed_in
      return if authenticated?

      redirect_to submit_audition_request_path(token: @audition_cycle.token), status: :see_other
    end

    # Everything the form shows besides the answers, for its first showing
    # and again after a problem.
    def load_form_pieces
      @profiles = Current.user.people.active.order(:created_at).to_a
      @missing_profile = missing_profile_pieces(@requestable)

      @does_choices = CastingLabel.choices(@audition_cycle.organization, CastingLabel::DOES)
      @does_chosen = if params.key?(:does_given)
                       Array(params[:does]).compact_blank
      else
                       CastingLabels.new(@audition_cycle.organization).names_by_person([ @requestable.id ], CastingLabel::DOES)[@requestable.id] || []
      end

      if @production && @audition_cycle.include_availability_section
        @shows = @production.shows.where(canceled: false).where("date_and_time >= ?", Time.current).order(:date_and_time)
        @shows = @shows.where(id: @audition_cycle.availability_show_ids) if @audition_cycle.availability_show_ids.present?
        @shows = @shows.to_a
        @availability = ShowAvailability.where(available_entity: @requestable, show_id: @shows.map(&:id))
                                        .to_h { |a| [ a.show_id.to_s, a.status.to_s ] }
        @availability.merge!(params[:availability].to_unsafe_h.transform_keys(&:to_s)) if params[:availability].present?
      else
        @shows = []
      end

      @audition_sessions = @audition_cycle.audition_sessions.includes(:location).where("start_at >= ?", Time.current).order(:start_at).to_a
      @sessions_ticked = if params.key?(:sessions_given)
                           Array(params[:session_ids]).map(&:to_s)
      else
                           AuditionSessionAvailability.where(available_entity: @requestable, audition_session_id: @audition_sessions.map(&:id), status: :available)
                                                      .pluck(:audition_session_id).map(&:to_s)
      end
      @current_booking = existing_booking if @audition_cycle.auditions_by_self_booked?
      @access_need = AccessNeed.find_by(person: @requestable, audition_cycle: @audition_cycle)
    end

    # What their profile still needs before they can send it: a headshot
    # and a résumé, when the audition's Form requires them (one box).
    def missing_profile_pieces(person)
      return [] unless @audition_cycle.resume_required?

      missing = []
      missing << "a headshot" unless person.profile_headshots.exists?
      missing << "a résumé" unless person.profile_resumes.exists?
      missing
    end

    def problems_before_saving
      problems = []
      problems << "Your profile needs #{@missing_profile.to_sentence} before you can send this." if @missing_profile.any?

      @missing_required_questions = @questions.select(&:required).reject { |question| answered?(question) }
      problems << "Please answer #{@missing_required_questions.map { |q| "\u201C#{q.text}\u201D" }.to_sentence}." if @missing_required_questions.any?

      if @audition_cycle.auditions_by_choice? && @audition_request.auditioning_by.blank?
        problems << "Please choose how you would like to audition."
      end

      if @shows.any? && @audition_cycle.require_all_availability && @shows.any? { |show| params.dig(:availability, show.id.to_s).blank? }
        @missing_availability = true
        problems << "Please say whether you can make each date."
      end

      if asks_for_sessions? && @audition_cycle.require_all_audition_availability && @audition_sessions.any? && @sessions_ticked.empty?
        @missing_sessions = true
        problems << "Please tick at least one session you can make."
      end

      if @audition_cycle.auditions_by_self_booked? && params[:audition_session_id].blank?
        @missing_slot = true
        problems << "Please choose a time for your audition."
      end
      problems
    end

    # Whether the form's list of sessions to tick applies to them: in person,
    # or their choice and they chose in person.
    def asks_for_sessions?
      return false unless @audition_cycle.include_audition_availability_section

      @audition_cycle.auditions_by_in_person? ||
        (@audition_cycle.auditions_by_choice? && @audition_request.auditioning_by_in_person?)
    end

    def answered?(question)
      answer = @audition_request.answers.find { |a| a.question_id == question.id }
      return answer&.file&.attached? || params.dig(:file_upload, question.id.to_s).present? if question.question_type == "file_upload"

      value = @answers[question.id.to_s]
      value.present? && !(value.is_a?(Hash) && value.values.all?(&:blank?)) && value != "{}"
    end

    def read_answers
      @answers = {}
      (params[:question]&.to_unsafe_h || {}).each do |id, raw|
        question = @questions.detect { |q| q.id.to_s == id.to_s }
        next unless question

        value = SignUpAnswers.stored_value(raw)
        answer = @audition_request.answers.detect { |a| a.question_id == question.id } || @audition_request.answers.build(question: question)
        answer.value = value
        @answers[id.to_s] = value
      end
    end

    # "What do you do?": added to what they do for this organization (the
    # team's What they do list), so casting finds them by it. Nothing the
    # team set is taken away (Tim, 2026-12-19).
    def save_what_they_do
      return unless @audition_cycle.ask_what_they_do && params.key?(:does_given)

      CastingLabels.new(@audition_cycle.organization).add!([ @requestable ], does: Array(params[:does]).compact_blank)
    end

    def save_show_availability
      return if @shows.empty? || params[:availability].blank?

      params[:availability].each do |show_id, status|
        next unless status.in?(%w[available unavailable])
        next unless @shows.any? { |show| show.id.to_s == show_id.to_s }

        ShowAvailability.find_or_initialize_by(available_entity: @requestable, show_id: show_id).update!(status: status)
      end
    end

    # The sessions they can make: ticked is available, the rest unavailable.
    def save_session_availability
      return unless params.key?(:sessions_given) && asks_for_sessions?

      @audition_sessions.each do |audition_session|
        status = @sessions_ticked.include?(audition_session.id.to_s) ? :available : :unavailable
        AuditionSessionAvailability.find_or_initialize_by(available_entity: @requestable, audition_session_id: audition_session.id).update!(status: status)
      end
    end

    # They choose a session: book it (or move to it), linked to their request.
    # Row-locks the session so two people can never take its last place.
    def book_session!(request)
      target = @audition_cycle.audition_sessions.find_by(id: params[:audition_session_id])
      raise SlotFull if target.nil? || target.start_at.past?

      slot = AuditionSession.lock.find(target.id)
      existing = existing_booking
      audition =
        if existing&.audition_session_id == slot.id || (existing && !@audition_cycle.allow_slot_changes)
          existing
        else
          raise SlotFull if slot.maximum_auditionees.present? && slot.auditions.count >= slot.maximum_auditionees

          if existing
            existing.update!(audition_session: slot)
            existing
          else
            Audition.create!(auditionable: @requestable, audition_session: slot)
          end
        end

      # They chose the time themselves, so it's confirmed (no accept step),
      # and they know of it already, so Notify never invites them again.
      audition.update!(audition_request: request, accepted_at: audition.accepted_at || Time.current,
                       invited_at: audition.invited_at || Time.current)
    end

    def existing_booking
      Audition.joins(:audition_session)
              .where(audition_sessions: { audition_cycle_id: @audition_cycle.id })
              .find_by(auditionable: @requestable)
    end

    def get_requestable_entity
      requestable_id = params[:requestable_id] || session[:requestable_id] || Current.user.person.id
      person = Person.find_by(id: requestable_id)

      if person.nil? || person.user_id != Current.user.id || person.archived?
        session[:requestable_id] = Current.user.person.id
        return Current.user.person
      end

      session[:requestable_id] = person.id
      person
    end

    def audition_request_params
      params.require(:audition_request).permit(:video_url, :auditioning_by)
    end

    # File-upload questions post as file_upload[question_id]; the answer row
    # gets its file here, and saves with the request.
    def attach_uploaded_files
      params[:file_upload]&.each do |id, file|
        next if file.blank? || !file.respond_to?(:original_filename)

        question = @questions.detect { |q| q.id.to_s == id.to_s && q.question_type == "file_upload" }
        next unless question

        answer = @audition_request.answers.detect { |a| a.question_id == question.id } ||
                 @audition_request.answers.build(question: question)
        answer.file.attach(file)
        answer.value = file.original_filename
        @answers[question.id.to_s] = answer.value
      end
    end
  end
end
