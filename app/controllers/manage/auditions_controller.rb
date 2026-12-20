# frozen_string_literal: true

module Manage
  # An audition: started from one window on Sign-ups (1.5.3, Tim 2026-12-19,
  # in place of the eight-step wizard), and its page, whose first section is
  # People. The other sections have controllers of their own
  # (AuditionSessions, AuditionForms, AuditionSettings).
  class AuditionsController < Manage::ManageController
    include AuditionPage

    skip_before_action :set_audition, only: %i[new create]
    before_action :ensure_can_change_audition, only: %i[destroy pause reopen close]

    # The window lives on Sign-ups; this address opens it there.
    def new
      redirect_to manage_signups_path(new: "audition")
    end

    def create
      choice = params.dig(:audition, :for).to_s
      production = Current.user.accessible_productions.find_by(id: choice) unless choice == "organization"
      return send_home("Choose who the audition is for.") if production.nil? && choice != "organization"
      allowed = production ? Current.user.manager_for_production?(production) : (Current.user.manager? || OrganizationAccess.allows?(Current.user, Current.organization, "signups", :manage))
      return send_home("You do not have permission to start an audition.") unless allowed

      @audition = Current.organization.audition_cycles.new(new_audition_params)
      @audition.production = production
      @audition.assign_attributes(active: true, form_reviewed: true, token: ShortKeyService.generate(type: :audition))

      # A production has one audition at a time (the model says so, naming it).
      if @audition.save
        redirect_to manage_audition_path(@audition), notice: "The audition is ready. Add questions on Form#{', and sessions on Sessions' if @audition.has_sessions?}, then share the link."
      else
        redirect_to manage_signups_path(new: "audition"), alert: @audition.errors.full_messages.to_sentence
      end
    end

    # People: everyone who sent an audition request, by stage, with one
    # person's card in the right column.
    def show
      @people = AuditionPeople.new(@audition, removed: params[:removed] == "1")
      @stage = @people.stages.include?(params[:stage]) ? params[:stage] : nil
      @does = params[:does].presence
      @rows = @people.rows
      @rows = @rows.select { |row| row.stage == @stage } if @stage
      @rows = @rows.select { |row| row.does.include?(@does) } if @does
      @chosen = @people.row_for(params[:person]) if params[:person].present?
      @notify = AuditionNotify.new(@audition) if can_change_audition?
    end

    def destroy
      name = @audition.display_name
      @audition.destroy!
      redirect_to manage_signups_path, notice: "#{name} is deleted.", status: :see_other
    end

    def pause
      @audition.update!(paused_at: Time.current)
      redirect_back_or_to manage_audition_path(@audition), notice: "Paused. Nobody new can send an audition request until you open it again.", status: :see_other
    end

    def reopen
      changes = { paused_at: nil }
      changes[:closes_at] = nil if @audition.closes_at&.past?
      changes[:active] = true
      if @audition.update(changes)
        redirect_back_or_to manage_audition_path(@audition), notice: "Open again.", status: :see_other
      else
        redirect_back_or_to manage_audition_path(@audition), alert: @audition.errors.full_messages.to_sentence, status: :see_other
      end
    end

    def close
      @audition.update!(closes_at: Time.current, paused_at: nil)
      redirect_back_or_to manage_audition_path(@audition), notice: "Closed. Everyone who sent an audition request is still here.", status: :see_other
    end

    private

    def new_audition_params
      params.require(:audition).permit(:name, :auditions_by, :video_with_request, :opens_at, :closes_at).tap do |p|
        p[:opens_at] = p[:opens_at].presence || Time.current
        p[:closes_at] = p[:closes_at].presence
        p[:name] = p[:name].to_s.squish.presence
        p[:video_with_request] = "not_asked" unless %w[in_person request].include?(p[:auditions_by])
      end
    end
  end
end
