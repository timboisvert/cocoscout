# frozen_string_literal: true

module Manage
  class AuditionCyclesController < Manage::ManageController
    before_action :set_production
    before_action :check_production_access
    before_action :set_audition_cycle,
                  only: %i[show form update destroy preview create_question update_question destroy_question reorder_questions
                           archive pause resume delete_confirm toggle_voting]
    before_action :set_question, only: %i[update_question destroy_question]
    before_action :ensure_user_is_manager, except: %i[preview show]

    def show
      # This page is the summary of an archived cycle. One that's still
      # running has its own page, the production's Auditions (Tim,
      # 2026-12-17: an open cycle opened here as "Archived Audition Cycle").
      if @audition_cycle.active
        flash.keep
        return redirect_to manage_signups_auditions_path(@production)
      end

      @custom_questions = @audition_cycle.questions.order(:position)
      @audition_requests = @audition_cycle.audition_requests.active.includes(:requestable).order(created_at: :desc)

      # For in-person auditions, get person requests
      @accepted_requests = @audition_requests.where(requestable_type: "Person")

      # Get people added to casts during this audition cycle via cast_assignment_stages
      person_ids = CastAssignmentStage.where(audition_cycle_id: @audition_cycle.id, assignable_type: "Person")
                                      .pluck(:assignable_id)
                                      .uniq
      @cast_people = Person.where(id: person_ids).order(:name)
    end

    def form
      # Auto-sync availability shows BEFORE building any in-memory questions —
      # otherwise an in-memory blank @question gets autosaved with the parent
      # and fails validation.
      @audition_cycle.sync_availability_shows!

      # Load existing question if question_id is present, otherwise create a new one
      if params[:question_id].present?
        @question = @audition_cycle.questions.find(params[:question_id])
      else
        @question = @audition_cycle.questions.new
        type_class = @question.question_type_class
        @question.question_options.build if type_class&.needs_options?
      end
      @questions = @audition_cycle.questions.order(:position)
      @shows = @production.shows.where("date_and_time >= ?", Time.current).order(:date_and_time)
    end

    def update
      params_to_update = audition_cycle_params

      # Convert form_reviewed to proper boolean
      if params_to_update[:form_reviewed].present?
        params_to_update[:form_reviewed] = params_to_update[:form_reviewed] == "1"
      end

      if params_to_update[:availability_show_ids].present?
        params_to_update[:availability_show_ids] = params_to_update[:availability_show_ids].reject(&:blank?).map(&:to_i)
        params_to_update[:availability_show_ids] = nil if params_to_update[:availability_show_ids].empty?
      end

      @audition_cycle.assign_attributes(params_to_update)

      # Open sign-up normalization (mirrors the wizard): always in-person slot
      # booking, never video, no session-availability rating, and no review team.
      # The settings form keeps those curated controls in the DOM (just hidden),
      # so ignore any stale values they submit when the mode is open.
      if @audition_cycle.signup_mode_open?
        @audition_cycle.allow_in_person_auditions = true
        @audition_cycle.allow_video_submissions = false
        @audition_cycle.include_audition_availability_section = false
      end

      # Reviewer fields are submitted top-level (not nested under :audition_cycle)
      if params[:reviewer_access_type].present? && !@audition_cycle.signup_mode_open?
        @audition_cycle.reviewer_access_type = params[:reviewer_access_type]
      end

      if @audition_cycle.save
        # Sync specific reviewers if reviewer_access_type was submitted
        if params[:reviewer_access_type].present? && !@audition_cycle.signup_mode_open?
          @audition_cycle.audition_reviewers.destroy_all
          if params[:reviewer_access_type] == "specific"
            (params[:reviewer_person_ids] || []).each do |person_id|
              next if person_id.blank?
              @audition_cycle.audition_reviewers.create!(person_id: person_id)
            end
          end
        end

        # Redirect based on source
        if params[:redirect_to] == "form"
          redirect_to manage_form_signups_auditions_cycle_path(@production, @audition_cycle, tab: params[:tab]),
                      notice: "Form saved",
                      status: :see_other
        else
          redirect_to manage_settings_signups_auditions_cycle_path(@production, @audition_cycle),
                      notice: "Audition Settings successfully updated",
                      status: :see_other
        end
      else
        # On error, render the appropriate view
        if params[:redirect_to] == "form"
          setup_form_variables
          render :form, status: :unprocessable_content
        else
          render template: "manage/auditions/settings", status: :unprocessable_content
        end
      end
    end

    # DELETE /audition_cycles/1
    def delete_confirm
      # Confirmation page before deleting
      return unless @audition_cycle.active

      redirect_to manage_signups_auditions_cycle_path(@production, @audition_cycle),
                  alert: "Only archived audition cycles can be deleted"
    end

    def destroy
      if @audition_cycle.active
        redirect_to manage_signups_auditions_cycle_path(@production, @audition_cycle),
                    alert: "Only archived audition cycles can be deleted"
        return
      end

      @audition_cycle.destroy!
      redirect_to manage_signups_auditions_path(@production), notice: "Audition Cycle was successfully deleted",
                                                                 status: :see_other
    end

    def preview
      @audition_request = AuditionRequest.new
      @person = Person.new
      @questions = @audition_cycle.questions.order(:position)
      @answers = {}

      # Load shows for availability section if enabled
      if @audition_cycle.include_availability_section
        @shows = @production.shows.where("date_and_time >= ?", Time.current).order(:date_and_time)

        # Filter shows by selected show ids if specified
        @shows = @shows.where(id: @audition_cycle.availability_show_ids) if @audition_cycle.availability_show_ids.present?

        # Initialize empty availability data for preview
        @availability = {}
      end

      # Load audition sessions for audition availability section if enabled
      if @audition_cycle.include_audition_availability_section
        # For preview, show all sessions (not just future ones) so managers can see what was set up
        @audition_sessions = @audition_cycle.audition_sessions.order(:start_at)

        # Initialize empty audition availability data for preview
        @audition_availability = {}
      end
    end

    # POST /audition_cycles/:id/create_question
    def create_question
      @question = Question.new(question_params)
      @question.questionable = @audition_cycle
      # Set position to the end of the list
      max_position = @audition_cycle.questions.maximum(:position)
      @question.position = max_position ? max_position + 1 : 1
      @questions = @audition_cycle.questions.order(:position)

      if @question.save
        redirect_to manage_form_signups_auditions_cycle_path(@production, @audition_cycle, questions_open: true, tab: 2),
                    notice: "Question was successfully created"
      else
        @question_error = true
        setup_form_variables
        render :form, status: :unprocessable_content
      end
    end

    # PATCH/PUT /audition_cycles/:id/update_question/:question_id
    def update_question
      if @question.update(question_params)
        redirect_to manage_form_signups_auditions_cycle_path(@production, @audition_cycle, questions_open: true, tab: 2),
                    notice: "Question was successfully updated", status: :see_other
      else
        setup_form_variables
        render :form, status: :unprocessable_content
      end
    end

    # DELETE /audition_cycles/:id/destroy_question/:question_id
    def destroy_question
      @question.destroy!
      redirect_to manage_form_signups_auditions_cycle_path(@production, @audition_cycle, questions_open: true, tab: 2),
                  notice: "Question was successfully deleted", status: :see_other
    end

    # POST /audition_cycles/:id/reorder_questions
    def reorder_questions
      ids = params[:ids]
      questions = @audition_cycle.questions.where(id: ids)
      ActiveRecord::Base.transaction do
        ids.each_with_index do |id, idx|
          questions.find { |q| q.id == id.to_i }&.update(position: idx + 1)
        end
      end
      head :ok
    end

    # PATCH /audition_cycles/:id/archive
    def archive
      if @audition_cycle.update(active: false)
        redirect_to manage_signups_auditions_path(@production), notice: "Audition Cycle has been archived",
                                                                   status: :see_other
      else
        redirect_to manage_signups_auditions_path(@production), alert: "Failed to archive Audition Cycle",
                                                                   status: :see_other
      end
    end

    # Pause auditions (Ronnie couldn't find how to stop Rising Stars taking
    # applications, 2026-11-11: the only way was a Close At date in Settings,
    # which an open-ended cycle shouldn't need). The dates stay as they are
    # and so do the requests already in; Resume takes the pause off.
    def pause
      @audition_cycle.update!(paused_at: Time.current)
      redirect_to manage_signups_auditions_path(@production),
                  notice: "Auditions are paused. Nobody new can #{@audition_cycle.signup_mode_open? ? 'sign up' : 'send a request'} until you resume them.",
                  status: :see_other
    end

    def resume
      @audition_cycle.update!(paused_at: nil)
      redirect_to manage_signups_auditions_path(@production), notice: "Auditions are open again.", status: :see_other
    end

    # PATCH /audition_cycles/:id/toggle_voting
    def toggle_voting
      voting_type = params[:voting_type] || "request"
      voting_enabled = params[:voting_enabled]

      if voting_type == "audition"
        if @audition_cycle.update(audition_voting_enabled: voting_enabled)
          render json: { success: true, voting_enabled: @audition_cycle.audition_voting_enabled }
        else
          render json: { success: false, error: "Failed to update voting status" }, status: :unprocessable_content
        end
      else
        if @audition_cycle.update(voting_enabled: voting_enabled)
          render json: { success: true, voting_enabled: @audition_cycle.voting_enabled }
        else
          render json: { success: false, error: "Failed to update voting status" }, status: :unprocessable_content
        end
      end
    end

    private

    def setup_form_variables
      # Preserve @question if a caller has already loaded it (e.g. an
      # error branch after question validation failed — we'd lose the
      # user's submitted values + errors by reloading from the DB).
      if @question.blank?
        if params[:question_id].present?
          @question = @audition_cycle.questions.find(params[:question_id])
        else
          @question = @audition_cycle.questions.new
          type_class = @question.question_type_class
          @question.question_options.build if type_class&.needs_options?
        end
      end
      @questions = @audition_cycle.questions.order(:position)
      # The Availability section renders @shows; the page errors out
      # without this when we render :form from an error branch.
      @shows = @production.shows.where("date_and_time >= ?", Time.current).order(:date_and_time)
    end

    def set_production
      unless Current.organization
        redirect_to select_organization_path, alert: "Please select an organization first."
        return
      end
      @production = Current.organization.productions.find(params.expect(:production_id))
      sync_current_production(@production)
    end

    def set_audition_cycle
      # Scoped through the (already org-verified) production — a bare find here
      # let any manager open another org's cycle by pairing their own
      # production_id with a foreign cycle id.
      @audition_cycle = @production.audition_cycles.find(params.expect(:id))
    end

    def set_question
      @question = @audition_cycle.questions.find(params[:question_id]) if params[:question_id]
    end

    def audition_cycle_params
      # No production_id: it let an update move a cycle (and its applicants)
      # into another org's production.
      params.require(:audition_cycle).permit(:opens_at, :closes_at, :audition_type,
                                             :signup_mode, :allow_slot_changes,
                                             :allow_video_submissions, :allow_in_person_auditions,
                                             :listed_in_directory, :resume_required,
                                             :instruction_text, :notify_on_submission,
                                             :video_field_text, :success_text, :token, :include_availability_section, :require_all_availability, :include_audition_availability_section, :require_all_audition_availability, :form_reviewed, availability_show_ids: [])
    end

    def question_params
      # No questionable_id/type: the question's form is set from the URL, and
      # taking it from params let an update move a question onto any org's form.
      params.require(:question).permit(:key, :text, :question_type, :required, :show_when_casting,
                                       question_options_attributes: %i[id text _destroy])
    end
  end
end
