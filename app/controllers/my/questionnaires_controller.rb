# frozen_string_literal: true

module My
  class QuestionnairesController < ApplicationController
    allow_unauthenticated_access only: [ :inactive ]
    skip_before_action :show_my_sidebar, only: %i[form submitform success inactive]
    before_action :set_questionnaire_and_questions

    def form
      @person = Current.user.person

      # Check if person is invited
      unless @questionnaire.questionnaire_invitations.exists?(invitee: @person)
        redirect_to my_dashboard_path, alert: "You are not invited to this questionnaire"
        return
      end

      @respondent = @person

      # Check if questionnaire is still accepting responses
      unless @questionnaire.accepting_responses
        redirect_to my_questionnaire_inactive_path(token: @questionnaire.token), status: :see_other
        return
      end

      # Check if they've already responded (within this context)
      if @questionnaire.questionnaire_responses.exists?(respondent: @respondent, context: @context)
        @questionnaire_response = @questionnaire.questionnaire_responses.find_by(respondent: @respondent, context: @context)
        @answers = {}
        @questions.each do |question|
          answer = @questionnaire_response.questionnaire_answers.find_by(question: question)
          @answers[question.id.to_s] = answer.value if answer
        end
      else
        @questionnaire_response = QuestionnaireResponse.new
        @answers = {}
        @questions.each do |question|
          @answers[question.id.to_s] = ""
        end
      end
    end

    def submitform
      @person = Current.user.person

      # Check if person is invited
      unless @questionnaire.questionnaire_invitations.exists?(invitee: @person)
        redirect_to my_dashboard_path, alert: "You are not invited to this questionnaire"
        return
      end

      @respondent = @person

      # Check if questionnaire is still accepting responses
      unless @questionnaire.accepting_responses
        redirect_to my_questionnaire_inactive_path(token: @questionnaire.token), status: :see_other
        return
      end

      # Associate the person with the organization if not already
      organization = @questionnaire.organization
      @person.organizations << organization unless @person.organization_ids.include?(organization.id)

      # Preload questions by ID for efficient lookup
      questions_by_id = @questions.index_by(&:id)

      # Check if updating existing response (within this context)
      existing_response = @questionnaire.questionnaire_responses.find_by(respondent: @respondent, context: @context)

      if existing_response
        @questionnaire_response = existing_response

        # Preload existing answers for this response
        existing_answers = @questionnaire_response.questionnaire_answers.index_by(&:question_id)

        # Update the answers
        @answers = {}
        params[:question]&.each do |id, keyValue|
          question_id = id.to_i
          answer = existing_answers[question_id] || @questionnaire_response.questionnaire_answers.build(question: questions_by_id[question_id])
          answer.value = keyValue
          answer.save!
          @answers[id.to_s] = answer.value
        end

        # Handle file uploads for file_upload questions
        params[:file_upload]&.each do |id, file|
          question_id = id.to_i
          next unless file.present? && questions_by_id[question_id]&.question_type == "file_upload"

          answer = existing_answers[question_id] || @questionnaire_response.questionnaire_answers.find_or_create_by!(question: questions_by_id[question_id])
          answer.file.attach(file)
          answer.value = file.original_filename
          answer.save!
          @answers[id.to_s] = answer.value
        end
      else
        # New response
        @questionnaire_response = QuestionnaireResponse.new(respondent: @respondent, context: @context)
        @questionnaire_response.questionnaire = @questionnaire

        # Loop through the questions and store the answers
        @answers = {}
        params[:question]&.each do |question|
          question_id = question.first.to_i
          answer = @questionnaire_response.questionnaire_answers.build
          answer.question = questions_by_id[question_id]
          answer.value = question.last
          @answers[answer.question.id.to_s] = answer.value
        end
      end

      # Validate required questions
      @missing_required_questions = []
      @questions.select(&:required).each do |question|
        answer_value = @answers[question.id.to_s]

        if question.question_type == "file_upload"
          # For file uploads, check if a file was uploaded (new or existing)
          has_file = params.dig(:file_upload, question.id.to_s).present?
          has_existing = existing_response && existing_response.questionnaire_answers.find_by(question: question)&.file&.attached?
          @missing_required_questions << question unless has_file || has_existing
        elsif answer_value.blank? || (answer_value.is_a?(Hash) && answer_value.values.all?(&:blank?))
          @missing_required_questions << question
        end
      end

      # Validate and save
      if @missing_required_questions.any?
        render :form, status: :unprocessable_content
      elsif @questionnaire_response.valid?
        @questionnaire_response.save!

        # Attach files for new responses (after save so answer records have IDs).
        # File-only questions have no question[] entry, so their answer row may
        # not exist yet — create it rather than dropping the upload.
        if existing_response.nil?
          params[:file_upload]&.each do |id, file|
            question_id = id.to_i
            next unless file.present? && questions_by_id[question_id]&.question_type == "file_upload"

            answer = @questionnaire_response.questionnaire_answers.find_by(question_id: question_id) ||
                     @questionnaire_response.questionnaire_answers.create!(question: questions_by_id[question_id])
            answer.file.attach(file)
            answer.update!(value: file.original_filename)
          end
        end

        redirect_to my_questionnaire_success_path(token: @questionnaire.token), status: :see_other
      else
        render :form
      end
    end

    def success; end

    def inactive
      return unless @questionnaire.accepting_responses && params[:force].blank?

      redirect_to my_questionnaire_form_path(token: @questionnaire.token), status: :see_other
    end

    private

    def set_questionnaire_and_questions
      @questionnaire = Questionnaire.find_by(token: params[:token].upcase)
      @questions = @questionnaire.questions.order(:position) if @questionnaire.present?

      if @questionnaire.nil?
        redirect_to root_path, alert: "Invalid questionnaire"
        return
      end

      @production = @questionnaire.production
      resolve_context

      # Context-aware name for display
      @context_name = if @context.is_a?(CourseOffering)
                        @context.title
      elsif @production
                        @production.name
      else
                        @questionnaire.organization.name
      end
    end

    ALLOWED_CONTEXT_TYPES = %w[CourseOffering Show Production].freeze

    def resolve_context
      @context = nil
      return if params[:ctx].blank?

      type, id = params[:ctx].split("-", 2)
      return unless type.in?(ALLOWED_CONTEXT_TYPES) && id.present?

      @context = type.constantize.find_by(id: id)
    end

    def ensure_user_is_signed_in
      return if authenticated?

      redirect_to my_questionnaire_form_path(token: params[:token]), status: :see_other
    end
  end
end
