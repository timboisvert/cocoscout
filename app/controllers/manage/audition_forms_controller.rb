# frozen_string_literal: true

module Manage
  # An audition's Form section (1.5.3): the words above the form, beside
  # the video link and after sending, whether a résumé is required, the
  # dates people are asked about, and the questions.
  class AuditionFormsController < Manage::ManageController
    include AuditionPage
    include TalentPoolAccess

    before_action :ensure_can_change_audition, except: %i[show preview]
    before_action :set_question, only: %i[update_question destroy_question]

    def show
      @audition.sync_availability_shows! if @audition.production
      @question = @audition.questions.new
      @questions = @audition.questions.order(:position).includes(:question_options)
      @does_choices = CastingLabel.choices(@audition.organization, CastingLabel::DOES)
      @shows = @audition.production ? @audition.production.shows.where("date_and_time >= ?", Time.current).where(canceled: false).order(:date_and_time) : Show.none
    end

    def update
      fields = params.require(:audition).permit(:instruction_text, :video_field_text, :success_text, :resume_required, :ask_what_they_do,
                                                :include_availability_section, :require_all_availability,
                                                :include_audition_availability_section, :require_all_audition_availability, availability_show_ids: [])
      if fields.key?(:availability_show_ids)
        ids = fields[:availability_show_ids].compact_blank.map(&:to_i)
        fields[:availability_show_ids] = ids.presence
      end
      if @audition.update(fields)
        redirect_to manage_audition_form_path(@audition), notice: "Saved.", status: :see_other
      else
        redirect_to manage_audition_form_path(@audition), alert: @audition.errors.full_messages.to_sentence, status: :see_other
      end
    end

    # The performer's own form, as they see it, with sending turned off.
    def preview
      redirect_to my_submit_audition_request_form_path(token: @audition.token, preview: 1)
    end

    def create_question
      question = @audition.questions.new(question_params)
      question.position = @audition.questions.maximum(:position).to_i + 1
      if question.save
        redirect_to manage_audition_form_path(@audition), notice: "The question is added.", status: :see_other
      else
        redirect_to manage_audition_form_path(@audition), alert: question.errors.full_messages.to_sentence, status: :see_other
      end
    end

    def update_question
      if @question.update(question_params)
        redirect_to manage_audition_form_path(@audition), notice: "The question is saved.", status: :see_other
      else
        redirect_to manage_audition_form_path(@audition), alert: @question.errors.full_messages.to_sentence, status: :see_other
      end
    end

    def destroy_question
      @question.destroy!
      redirect_to manage_audition_form_path(@audition), notice: "The question is deleted.", status: :see_other
    end

    # Move up or Move down in a question's menu.
    def reorder_questions
      questions = @audition.questions.order(:position, :id).to_a
      index = questions.index { |question| question.id == params[:question_id].to_i }
      other = index && index + params[:by].to_i
      if index && other.between?(0, questions.size - 1)
        questions[index], questions[other] = questions[other], questions[index]
        Question.transaction { questions.each_with_index { |question, i| question.update_columns(position: i + 1) } }
      end
      redirect_to manage_audition_form_path(@audition), status: :see_other
    end

    private

    def set_question
      @question = @audition.questions.find(params[:question_id])
    end

    # Never questionable_id or type: the question's form is the URL's.
    def question_params
      params.require(:question).permit(:key, :text, :question_type, :required, :show_when_casting, question_options_attributes: %i[id text _destroy])
    end
  end
end
