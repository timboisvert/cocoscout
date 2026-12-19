# frozen_string_literal: true

module Manage
  # A sign-up (1.5.3): started from one window, then its page, with the dates
  # down the left and the chosen date's spots beside them. Everything else
  # about it is on its Settings page (SignUpFormSettingsController); a
  # person's What they do, talent pools, and casting are SignUpPeopleController.
  class SignUpFormsController < Manage::ManageController
    include TalentPoolAccess

    before_action :set_production, except: %i[org_index new create]
    before_action :set_sign_up_form, except: %i[org_index index archived new create]
    # Production team viewers look; managers change things (Tim, 2026-10-17).
    before_action :ensure_user_is_manager, except: %i[org_index index archived show preview print_list new create]

    # GET /signups/forms (org-wide)
    def org_index
      @productions = Current.user.accessible_productions.castable.includes(:sign_up_forms).order(:name)
      @sign_up_forms = SignUpForm.where(production: @productions)
                                 .not_archived
                                 .includes(:production, :sign_up_form_instances, :sign_up_slots)
                                 .order(created_at: :desc)
      @forms_by_production = @sign_up_forms.group_by(&:production)
    end

    # GET /signups/forms/:production_id (production-level)
    def index
      @sign_up_forms = @production.sign_up_forms.not_archived.order(created_at: :desc)
      @archived_count = @production.sign_up_forms.archived.count
    end

    def archived
      @sign_up_forms = @production.sign_up_forms.archived.order(archived_at: :desc)
    end

    # The window, open, for a link from anywhere (the Sign-ups home's New).
    def new
      @window = NewSignUp.new(Current.user, production_id: params[:production_id])
      redirect_to(manage_signups_path, alert: "You don't manage a production to add a sign-up to.") if @window.productions.empty?
    end

    def create
      @window = NewSignUp.new(Current.user, production_id: params.dig(:sign_up, :production_id))
      return redirect_to(manage_signups_path, alert: "You don't manage a production to add a sign-up to.") if @window.productions.empty?

      form = @window.create(sign_up_params)
      if form
        redirect_to manage_signups_form_path(form.production, form), notice: "#{form.name} was created. It opens #{@window.opening_words(form)}."
      else
        render :new, status: :unprocessable_content
      end
    end

    def show
      @page = SignUpPage.new(@sign_up_form, instance_id: params[:instance_id], earlier: params[:earlier].present?, more: params[:more].present?)
    end

    def destroy
      @sign_up_form.destroy
      redirect_to manage_signups_path, notice: "#{@sign_up_form.name} was deleted."
    end

    def create_question
      next_position = (@sign_up_form.questions.maximum(:position) || 0) + 1
      @question = @sign_up_form.questions.new(question_params.merge(position: next_position))
      if @question.save
        redirect_to questions_path, notice: "The question was added."
      else
        redirect_to questions_path, alert: @question.errors.full_messages.to_sentence
      end
    end

    def update_question
      @question = @sign_up_form.questions.find(params[:question_id])
      if @question.update(question_params)
        redirect_to questions_path, notice: "The question was changed."
      else
        redirect_to questions_path, alert: @question.errors.full_messages.to_sentence
      end
    end

    def destroy_question
      @sign_up_form.questions.find(params[:question_id]).destroy
      redirect_to questions_path, notice: "The question was deleted."
    end

    def reorder_questions
      Array(params[:ids]).each_with_index do |id, index|
        @sign_up_form.questions.find(id).update(position: index + 1)
      end
      head :ok
    end

    # Someone added to a spot by the team: a held-back spot too, since
    # holding it back is for them to give.
    def register
      slot = @sign_up_form.sign_up_slots.find(params[:slot_id])
      person = Current.organization.people.find(params[:person_id])
      slot.register!(person: person, held_ok: true)
      redirect_to page_path(slot), notice: "#{person.name} was added to spot #{slot_number(slot)}."
    rescue ActiveRecord::RecordInvalid, RuntimeError => e
      redirect_to page_path(slot), alert: e.message
    end

    def cancel_registration
      registration = find_form_registration!(params[:registration_id])
      slot = registration.sign_up_slot
      registration.cancel!
      redirect_to page_path(slot), notice: "#{registration.display_name}'s spot was canceled."
    end

    # Another spot on the same date.
    def move_registration
      registration = find_form_registration!(params[:registration_id])
      target = @sign_up_form.sign_up_slots.find_by(id: params[:target_slot_id], sign_up_form_instance_id: registration.sign_up_slot.sign_up_form_instance_id)
      return redirect_to(page_path(registration.sign_up_slot), alert: "Choose an open spot on the same date.") unless target
      return redirect_to(page_path(target), alert: "That spot is taken.") if target.spots_remaining.zero?

      registration.update!(sign_up_slot: target, position: (target.sign_up_registrations.maximum(:position) || 0) + 1)
      redirect_to page_path(target), notice: "#{registration.display_name} was moved to spot #{slot_number(target)}."
    end

    def preview
      @preview_instance = @sign_up_form.sign_up_form_instances
                                       .includes(show: :location)
                                       .joins(:show)
                                       .where("shows.date_and_time > ?", Time.current)
                                       .where(shows: { canceled: false })
                                       .order("shows.date_and_time ASC, sign_up_form_instances.id ASC")
                                       .first
      @slots = @preview_instance&.sign_up_slots&.order(:position) || []
      @preview_show = @preview_instance&.show
      @questions = SignUpAnswers.questions_for(@sign_up_form)
    end

    def print_list
      @instances = @sign_up_form.sign_up_form_instances
                                .joins(:show)
                                .includes(:show, sign_up_slots: { sign_up_registrations: :person })
                                .where.not(status: "cancelled")
                                .order("shows.date_and_time ASC, sign_up_form_instances.id ASC")
      @current_instance = @instances.find_by(id: params[:instance_id]) if params[:instance_id].present?
      @current_instance ||= @instances.find(&:open?) || @instances.find { |i| i.show.date_and_time > Time.current } || @instances.last
      @slots = @current_instance&.sign_up_slots&.order(:position)&.includes(sign_up_registrations: [ :person, { answers: :question } ]) || []
      @show = @current_instance&.show
      render layout: "print"
    end

    def toggle_active
      @sign_up_form.update!(active: !@sign_up_form.active)
      words = @sign_up_form.active? ? "is turned on" : "is turned off. Nobody can sign up until it is turned on again"
      redirect_to manage_signups_form_path(@production, @sign_up_form), notice: "#{@sign_up_form.name} #{words}."
    end

    def archive
      @sign_up_form.archive!
      redirect_to manage_signups_path, notice: "#{@sign_up_form.name} was archived."
    end

    def unarchive
      @sign_up_form.unarchive!
      redirect_to manage_signups_form_path(@production, @sign_up_form), notice: "#{@sign_up_form.name} was restored."
    end

    # To another production: only a sign-up for every date of a kind, which
    # takes the new production's dates of that kind.
    def transfer
      target = Current.user.accessible_productions.where(organization: Current.organization).find_by(id: params[:target_production_id])
      return redirect_to(manage_signups_form_path(@production, @sign_up_form), alert: "Choose a production to move it to.") if target.nil? || target.id == @production.id
      return redirect_to(manage_signups_form_path(@production, @sign_up_form), alert: "A sign-up for one date stays with that date's production.") unless @sign_up_form.repeated?

      SignUpFormTransferService.transfer(@sign_up_form, target)
      redirect_to manage_signups_form_path(target, @sign_up_form), notice: "#{@sign_up_form.name} was moved to #{target.name}."
    end

    private

    # A registration may only be acted on through the form it belongs to.
    def find_form_registration!(id)
      registration = SignUpRegistration.find(id) # rubocop:disable CocoScout/UnscopedFind -- checked against @sign_up_form immediately below
      raise ActiveRecord::RecordNotFound unless registration.sign_up_slot&.sign_up_form_id == @sign_up_form.id

      registration
    end

    def page_path(slot)
      manage_signups_form_path(@production, @sign_up_form, instance_id: slot&.sign_up_form_instance_id)
    end

    def questions_path = manage_settings_section_signups_form_path(@production, @sign_up_form, section: "questions")

    def slot_number(slot) = slot.name.presence || slot.position.to_s

    def set_production
      return redirect_to(select_organization_path, alert: "Please select an organization first.") unless Current.organization

      @production = Current.organization.productions.find(params[:production_id])
      sync_current_production(@production)
    end

    def set_sign_up_form
      @sign_up_form = @production.sign_up_forms.find(params[:id])
    end

    def sign_up_params
      params.require(:sign_up).permit(:name, :production_id, :dates, :event_type, :show_id, :spots, :spot_count, :selection)
    end

    def question_params
      params.require(:question).permit(
        :text, :question_type, :required, :show_when_casting,
        question_options_attributes: %i[id text position _destroy]
      )
    end
  end
end
