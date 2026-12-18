# frozen_string_literal: true

module Manage
  # The cast for a production's whole run (WholeRun): who is cast in each
  # role and who covers it, a cover stepping in on one date, and notifying
  # the cast of every date at once.
  class RunCastsController < Manage::ManageController
    before_action :set_production
    before_action :check_production_access
    before_action :ensure_user_is_manager
    before_action :set_role, except: :notify

    def update
      run.set!(@role, cast_ids: params[:cast_ids], cover_ids: params[:cover_ids])
      redirect_to back, notice: "#{@role.name} is saved. Every coming date follows."
    end

    def step_in
      show = @production.shows.find_by(id: params[:show_id])
      cover = Current.organization.people.find_by(id: params[:cover_id])
      out = Current.organization.people.find_by(id: params[:out_id])
      if show && cover && out && run.step_in!(@role, show, cover: cover, out: out)
        redirect_to back, notice: "#{cover.name} covers #{@role.name} on #{show.date_and_time.strftime('%A, %B %-d')}. The other dates did not change."
      else
        redirect_to back, alert: "Choose a date, who is out, and the cover who steps in."
      end
    end

    def step_out
      show = @production.shows.find_by(id: params[:show_id])
      cover = Current.organization.people.find_by(id: params[:cover_id])
      run.step_out!(@role, show, cover: cover) if show && cover
      redirect_to back, notice: "#{@role.name} is back with the cast on #{show&.date_and_time&.strftime('%A, %B %-d')}."
    end

    # One message each, listing every coming date they are in.
    def notify
      people = Current.organization.people.where(id: run.assignments_by_person.keys).index_by(&:id)
      sent = run.assignments_by_person.count do |id, assignments|
        next false unless people[id] && CastDatesNotice.send!(people[id], assignments, organization: Current.organization)

        assignments.each do |one|
          one.show.show_cast_notifications.find_or_initialize_by(assignable: people[id], role: one.role).update!(notification_type: :cast, notified_at: Time.current)
        end
        true
      end
      redirect_to back, notice: sent.zero? ? "Nobody in the cast has a CocoScout account to notify yet." : "#{sent} #{sent == 1 ? 'person was' : 'people were'} notified of their dates."
    end

    private

    def run = @run ||= WholeRun.new(@production)
    def back = manage_casting_production_path(@production)

    def set_production
      return redirect_to(select_organization_path, alert: "Please select an organization first.") unless Current.organization

      @production = Current.organization.productions.find(params[:production_id])
      sync_current_production(@production)
      redirect_to(back, alert: "This production is cast date by date.") unless @production.cast_for_run?
    end

    def set_role
      @role = @production.roles.where(show_id: nil).find(params[:role_id])
    end
  end
end
