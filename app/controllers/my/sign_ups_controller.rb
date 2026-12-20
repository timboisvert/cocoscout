# frozen_string_literal: true

module My
  # Taking a spot on a sign-up (1.5.3, Tim's drawings P-signup, P-success,
  # P-not-open): one page in the public pages' frame, in the order it is
  # done (who, the spot, the questions, then one button), with no window to
  # confirm. Everyone signs in to take a spot (Tim, 2026-12-19: signing up
  # without an account and the waitlist are gone).
  class SignUpsController < ApplicationController
    # Signed out, every page but these three goes to the sign-up's own sign-in
    # page (require_sign_in), not the plain one, so they see what they're joining.
    allow_unauthenticated_access
    skip_before_action :show_my_sidebar
    before_action :resume_session
    before_action :set_sign_up_form
    before_action :require_sign_in, except: %i[entry inactive reminder]

    layout :sign_up_layout

    def entry
      return redirect_to(my_sign_up_form_path(@code), status: :see_other) if authenticated?
      return redirect_to(my_sign_up_inactive_path(@code)) unless @sign_up_form.status_service.accepting_registrations?

      @user = User.new
      session[:return_to] = my_sign_up_form_path(@code)
    end

    def form
      # The back button must never show a spot as still free.
      response.headers["Cache-Control"] = "no-cache, no-store, must-revalidate"
      response.headers["Pragma"] = "no-cache"
      response.headers["Expires"] = "0"

      # A preview (a sign-up's Preview the form) is the page itself with
      # nothing that saves: no hold is taken and Sign up is off. It needs no
      # permission of its own, since it can change nothing.
      @preview = params[:preview].present?
      load_form
      return if @show_date_picker

      change_and_cancel_rules
      @use_slot_locking = false if @preview
      return if @preview

      unless @is_accepting_registrations || @my_registrations.present? || @registrations_visible
        redirect_to my_sign_up_inactive_path(@code)
      end
    end

    def submit_form
      return redirect_to(my_sign_up_inactive_path(@code)) unless @sign_up_form.status_service.accepting_registrations?

      if @sign_up_form.repeated? && params[:instance_id].present?
        @instance = @sign_up_form.sign_up_form_instances.joins(:show)
                                 .where(status: "open").where("COALESCE(sign_up_form_instances.closes_at, shows.date_and_time) > ?", Time.current)
                                 .find_by(id: params[:instance_id])
        return redirect_to(my_sign_up_form_path(@code), alert: "Sign-ups for that date are closed.") unless @instance
      end
      @instance ||= current_instance

      existing = find_user_registrations
      if registrations_remaining_for_user(existing) <= 0
        return redirect_to(my_sign_up_success_path(@code, instance_id: @instance&.id))
      end

      answers = SignUpAnswers.read(SignUpAnswers.questions_for(@sign_up_form), params)
      return render_form_again(answers.problem, missing: answers.missing) if answers.problem

      slot = chosen_slot
      return render_form_again(@slot_problem) unless slot

      # Row-locked, so two people can never take the last place in a spot.
      # register! sends the confirmation (once: the page used to send it too).
      registration = SignUpSlot.transaction { SignUpSlot.lock.find(slot.id).register!(person: Current.user.person) }
      answers.save!(registration)
      SlotLockService.release(slot.id, lock_holder)
      record_access_need

      redirect_to my_sign_up_success_path(@code, instance_id: @instance.id), status: :see_other
    rescue RuntimeError => e
      render_form_again(e.message == "Queue is full" ? "The list is full." : "That spot was just taken. Please choose another.")
    end

    def success
      @instance = instance_from_param || current_instance
      @my_registrations = find_user_registrations
      return redirect_to(my_sign_up_form_path(@code)) if @my_registrations.empty?

      @show = @instance&.show
      @registrations_remaining = registrations_remaining_for_user(@my_registrations)
      change_and_cancel_rules
    end

    def change_slot
      @instance = instance_from_param || current_instance
      registration = find_user_registrations.find { |r| r.id.to_s == params[:registration_id].to_s } || find_user_registrations.first

      unless registration && @instance&.can_edit? && @sign_up_form.status_service.accepting_registrations?
        return redirect_to(my_sign_up_success_path(@code, instance_id: @instance&.id), alert: "This spot can't be changed any more.")
      end

      new_slot = @instance.sign_up_slots.find_by(id: params[:slot_id])
      # Locked, as taking a spot is: two people changing to the same spot at
      # once can't both land in it.
      moved = new_slot && !new_slot.is_held? && !held_by_someone_else?(new_slot) && new_slot.with_lock do
        next false if new_slot.sign_up_registrations.active.count >= new_slot.capacity

        registration.update!(sign_up_slot: new_slot)
        true
      end
      unless moved
        return redirect_to(my_sign_up_form_path(@code, instance_id: @instance.id, change: registration.id), alert: "That spot was just taken. Please choose another.")
      end

      SlotLockService.release(new_slot.id, lock_holder)
      SignUpRegistrantNotificationJob.perform_later(registration.id, :slot_changed)
      redirect_to my_sign_up_success_path(@code, instance_id: @instance.id),
                  notice: "You're now in #{helpers.spot_words(new_slot)}.", status: :see_other
    end

    def cancel_registration
      @instance = instance_from_param || current_instance
      registrations = find_user_registrations
      return redirect_to(my_sign_up_form_path(@code)) if registrations.empty?
      return redirect_to(my_sign_up_success_path(@code, instance_id: @instance&.id), alert: "This spot can't be canceled any more.") unless @instance&.can_cancel?

      registrations.each do |registration|
        registration.update!(status: "cancelled", cancelled_at: Time.current)
        SignUpRegistrantNotificationJob.perform_later(registration.id, :cancelled)
      end

      redirect_to my_sign_up_form_path(@code, instance_id: @instance.id), notice: "Your spot is canceled.", status: :see_other
    end

    def inactive
      return redirect_to(my_sign_up_form_path(@code)) if @sign_up_form.current_status[:accepting_registrations]

      @next_instance = next_scheduled_instance
      @opens_at = @next_instance&.opens_at
      @opens_at = nil if @opens_at && @opens_at <= Time.current
      # Turned off or archived, it says nothing about opening.
      @opens_at = nil unless @sign_up_form.active? && !@sign_up_form.archived?
    end

    # Their spot on their calendar.
    def calendar
      @instance = instance_from_param || current_instance
      registration = find_user_registrations.first
      show = @instance&.show
      return head(:not_found) unless registration && show

      ics = Ticketing::Calendar.ics([ {
        uid: "sign-up-registration-#{registration.id}@cocoscout.com",
        starts: show.date_and_time,
        ends: show.date_and_time + 2.hours,
        summary: [ @sign_up_form.name, (helpers.spot_words(registration.sign_up_slot).upcase_first if registration.sign_up_slot && !list_mode?) ].compact.join(": "),
        location: Ticketing::Calendar.place(show),
        description: "Your spot: #{my_sign_up_success_url(@code, instance_id: @instance.id)}"
      } ])
      send_data ics, filename: "#{@code.downcase}.ics", type: "text/calendar"
    end

    # A reminder of when sign-ups open, for the page that says they haven't.
    def reminder
      instance = next_scheduled_instance
      return head(:not_found) unless instance&.opens_at

      ics = Ticketing::Calendar.ics([ {
        uid: "sign-up-opens-#{instance.id}@cocoscout.com",
        starts: instance.opens_at,
        ends: instance.opens_at + 15.minutes,
        summary: "Sign-ups open: #{@sign_up_form.name}",
        location: nil,
        description: "Take a spot: #{my_sign_up_form_url(@code, instance_id: instance.id)}"
      } ])
      send_data ics, filename: "#{@code.downcase}-opens.ics", type: "text/calendar"
    end

    # Holding a spot while they finish the form (the form's hold setting).
    def lock_slot
      slot = @sign_up_form.sign_up_slots.find(params[:slot_id])
      if slot.is_held || slot.full?
        return render(json: { success: false, error: "That spot is taken." }, status: :unprocessable_content)
      end

      result = SlotLockService.acquire(slot.id, lock_holder, duration: @sign_up_form.slot_hold_seconds || 30)
      if result[:success]
        render json: { success: true, expires_in: result[:expires_in], slot_id: slot.id }
      else
        render json: { success: false, error: "Someone else is choosing that spot.", expires_in: result[:expires_in] }, status: :conflict
      end
    end

    def unlock_slot
      slot = @sign_up_form.sign_up_slots.find(params[:slot_id])
      SlotLockService.release(slot.id, lock_holder)
      render json: { success: true }
    end

    def slot_locks
      instance = instance_from_param || current_instance
      return render(json: { locks: {} }) unless instance

      render json: { locks: SlotLockService.bulk_lock_info(instance.sign_up_slots.pluck(:id), lock_holder) }
    end

    private

    # Whether the person may change or cancel their spot on this date.
    def change_and_cancel_rules
      @can_change = @instance&.can_edit? && @sign_up_form.status_service.accepting_registrations? && !list_mode?
      @can_cancel = @instance&.can_cancel?
    end

    def sign_up_layout
      action_name == "entry" ? resolve_layout : "public_form"
    end

    def require_sign_in
      return if authenticated?

      redirect_to my_sign_up_entry_path(@code), status: :see_other
    end

    def lock_holder
      Current.user&.id&.to_s || session.id.to_s
    end

    def set_sign_up_form
      @code = params[:code]
      @sign_up_form = SignUpForm.find_by!(short_code: @code)
      @production = @sign_up_form.production
      @public_form_organization = @production.organization
      # Dates and times on the page are the organization's, not the server's.
      use_time_zone_of(@public_form_organization)
    end

    # Spots are chosen one by one, or the next open one is given (the form
    # gives the next one, or keeps an open list).
    def list_mode?
      @sign_up_form.auto_assign? || @sign_up_form.slot_generation_mode == "open_list"
    end

    # Everything the form shows, for its first showing and again after a
    # problem (answers kept).
    def load_form
      if @sign_up_form.repeated?
        @open_instances = open_instances
        # `presence` each time: a hidden list answers false, never nil, and a
        # false date crashed the page and skipped Choose a date.
        @instance ||= instance_from_param(@open_instances)
        @instance ||= instance_from_param if @sign_up_form.show_registrations
        # A sign-up that is turned off or archived offers no dates: it goes
        # on to the closed page.
        if @instance.nil? && @open_instances.size > 1 && @sign_up_form.active? && !@sign_up_form.archived?
          @show_date_picker = true
          return
        end
        @instance ||= @open_instances.first
        @instance ||= last_past_instance if @sign_up_form.show_registrations
      else
        @instance ||= current_instance
      end

      @slots = @instance ? @instance.sign_up_slots.includes(sign_up_registrations: :person).order(:position).to_a : []
      @questions = SignUpAnswers.questions_for(@sign_up_form)
      @show = @instance&.show
      @my_registrations = find_user_registrations
      @registrations_remaining = registrations_remaining_for_user(@my_registrations)
      @can_register_more = @registrations_remaining.positive?
      @changing = @my_registrations.find { |r| r.id.to_s == params[:change].to_s } if params[:change].present? && @instance&.can_edit?
      @is_accepting_registrations = @sign_up_form.status_service.accepting_registrations?
      @registrations_visible = @sign_up_form.registrations_visible_for_show?(@show)
      @list_mode = list_mode?
      @use_slot_locking = @instance.present? && !@list_mode && @sign_up_form.slot_hold_enabled?
      @access_need = AccessNeed.find_by(person: Current.user.person, production: @production, audition_cycle: nil)
      @answers ||= {}
    end

    def render_form_again(problem, missing: [])
      flash.now[:alert] = problem
      @missing_questions = missing
      @answers = (params[:question]&.to_unsafe_h || {}).transform_keys(&:to_s)
      @chosen_slot_id = params[:slot_id].to_s
      load_form
      render :form, status: :unprocessable_content
    end

    # The spot they chose, or the next open one when the form gives it.
    # Nil, with @slot_problem set, when there isn't one to take.
    def chosen_slot
      open_slots = @instance.sign_up_slots.order(:position).to_a.reject { |s| s.is_held? || s.full? }

      if list_mode?
        slot = open_slots.find { |s| !held_by_someone_else?(s) }
        @slot_problem = "Every spot is taken." unless slot
        return slot
      end

      slot = @instance.sign_up_slots.find_by(id: params[:slot_id])
      if slot.nil?
        @slot_problem = "Please choose a spot."
      elsif slot.is_held? || slot.full?
        @slot_problem = "That spot was just taken. Please choose another."
        slot = nil
      elsif held_by_someone_else?(slot)
        @slot_problem = "Someone else is choosing that spot. Please choose another."
        slot = nil
      end
      slot
    end

    # Someone else is holding this spot while they finish the form.
    def held_by_someone_else?(slot)
      info = SlotLockService.lock_info(slot.id, lock_holder)
      info[:locked] && !info[:locked_by_me]
    end

    def record_access_need
      return unless params[:access_need]

      AccessNeed.record!(person: Current.user.person, production: @production,
                         needed: params.dig(:access_need, :needed) == "1", note: params.dig(:access_need, :note))
    end

    def open_instances
      @sign_up_form.sign_up_form_instances.joins(:show)
                   .where(status: "open").where("COALESCE(sign_up_form_instances.closes_at, shows.date_and_time) > ?", Time.current)
                   .order("shows.date_and_time ASC, sign_up_form_instances.id ASC")
                   .includes(show: :location).to_a
    end

    def instance_from_param(scope = nil)
      return nil if params[:instance_id].blank?

      if scope
        scope.find { |i| i.id.to_s == params[:instance_id].to_s }
      else
        @sign_up_form.sign_up_form_instances.includes(:show).find_by(id: params[:instance_id])
      end
    end

    def last_past_instance
      @sign_up_form.sign_up_form_instances.joins(:show)
                   .where("shows.date_and_time < ?", Time.current)
                   .order("shows.date_and_time DESC").includes(:show).first
    end

    def current_instance
      case @sign_up_form.scope
      when "single_event"
        @sign_up_form.sign_up_form_instances.first
      when "repeated"
        @sign_up_form.sign_up_form_instances.joins(:show)
                     .where(status: "open").where("COALESCE(sign_up_form_instances.closes_at, shows.date_and_time) > ?", Time.current)
                     .order("shows.date_and_time ASC, sign_up_form_instances.id ASC").first
      end
    end

    # The next date whose sign-ups haven't opened yet.
    def next_scheduled_instance
      @sign_up_form.sign_up_form_instances.joins(:show)
                   .where(status: "scheduled").where("shows.date_and_time > ?", Time.current)
                   .order("shows.date_and_time ASC").includes(show: :location).first
    end

    def find_user_registrations
      return [] unless @instance && Current.user&.person

      person = Current.user.person
      @instance.sign_up_registrations.includes(:sign_up_slot).where(person: person).where.not(status: "cancelled").to_a
    end

    def registrations_remaining_for_user(existing)
      return 0 unless @instance

      [ (@sign_up_form.registrations_per_person || 1) - existing.size, 0 ].max
    end
  end
end
