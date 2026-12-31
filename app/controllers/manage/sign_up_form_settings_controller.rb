# frozen_string_literal: true

module Manage
  # A sign-up's Settings (1.5.3): one page on the settings frame, a section
  # at a time, in place of the eleven-hundred-line page with five tabs. A
  # change to the dates or the spots that would take someone's spot asks
  # first, in a window over the same section.
  class SignUpFormSettingsController < Manage::ManageController
    SECTIONS = {
      "dates" => "Dates",
      "spots" => "Spots",
      "opening" => "Opening and closing",
      "changes" => "Changes and canceling",
      "holding" => "Holding spots back",
      "questions" => "Questions",
      "emails" => "Emails"
    }.freeze

    before_action :set_sign_up_form
    before_action :ensure_user_is_manager
    before_action :set_section

    def show
      load_section
    end

    def update
      # Each section by name, never a method built from the address.
      case @section
      when "dates" then update_dates
      when "spots" then update_spots
      when "opening" then update_opening
      when "changes" then update_changes
      when "holding" then update_holding
      when "questions" then update_questions
      when "emails" then update_emails
      end
    end

    private

    def update_dates
      if @sign_up_form.single_event?
        show = @production.shows.where(canceled: false).find_by(id: params[:show_id])
        return again("Choose the date.") unless show
        return saved if show.id == @sign_up_form.show_id

        taken = SignUpChange.new(@sign_up_form).taken_on_coming
        return ask(:move_date, show: show) if taken.positive? && params[:confirmed].blank?

        @sign_up_form.update!(show: show)
        return saved("The sign-up is now for #{show.date_and_time.strftime('%A, %B %-d')}.")
      end

      kinds = Array(params[:event_types]).compact_blank & EventTypes.all
      if params[:matching] == "event_types" && kinds.empty?
        return again("Choose at least one kind of date.")
      end

      @sign_up_form.assign_attributes(params[:matching] == "event_types" ? { event_matching: "event_types", event_type_filter: kinds } : { event_matching: "all", event_type_filter: [] })
      change = EventAssociationService.new(@sign_up_form).analyze_event_changes
      return ask(:dates, change: change) if change[:has_affected_registrations] && params[:confirmed].blank?

      SignUpForm.transaction do
        @sign_up_form.save!
        EventAssociationService.new(@sign_up_form).apply_event_changes!(affected_registration_action: :cancel)
      end
      saved
    end

    def update_spots
      change = SignUpChange.new(@sign_up_form)
      kind = params[:spots] == "open" ? "open_list" : "numbered"
      if kind != @sign_up_form.slot_generation_mode && change.taken_on_coming.positive?
        return again("People are signed up for dates coming up, so the kind of spots stays as it is. You can still change how many there are.")
      end

      attrs = { slot_generation_mode: kind, registrations_per_person: params[:registrations_per_person].to_i.clamp(1, 10),
                show_registrations: params[:show_registrations] == "1",
                hide_registrations_mode: params[:hide_registrations_mode] == "midnight_after" ? "midnight_after" : "event_start",
                slot_hold_enabled: params[:slot_hold_enabled] == "1",
                slot_hold_seconds: params[:slot_hold_seconds].to_i.clamp(10, 300) }
      if kind == "numbered"
        count = params[:spot_count].to_i
        return again("Enter how many spots each date has, from 1 to 100.") unless count.between?(1, 100)

        attrs.merge!(slot_count: count, slot_capacity: 1, slot_selection_mode: params[:selection] == "next" ? "auto_assign" : "choose_slot")
      else
        limit = params[:limit] == "limited" ? params[:list_limit].to_i : NewSignUp::OPEN_LIST_UNLIMITED
        return again("Enter how many people the list takes, from 1 to 1,000.") unless limit.between?(1, 1000) || limit == NewSignUp::OPEN_LIST_UNLIMITED

        attrs.merge!(slot_count: limit, slot_capacity: 1, slot_selection_mode: "auto_assign")
      end

      reshaped = attrs[:slot_count] != @sign_up_form.slot_count || kind != @sign_up_form.slot_generation_mode
      @sign_up_form.assign_attributes(attrs)
      losing = reshaped ? change.losing_spots : []
      return ask(:spots, losing: losing) if losing.any? && params[:confirmed].blank?

      SignUpForm.transaction do
        @sign_up_form.save!
        SlotManagementService.new(@sign_up_form).apply_slot_changes!(affected_registration_action: params[:affected] == "cancel" ? :cancel : :reassign) if reshaped
      end
      saved
    end

    def update_opening
      closes = params[:closes].to_s
      hours = params[:closes_hours].to_i.clamp(0, 24 * 30)
      @sign_up_form.assign_attributes(
        opens_days_before: params[:opens_days].to_i.clamp(0, 365), opens_hours_before: params[:opens_hours].to_i.clamp(0, 23), opens_minutes_before: 0,
        closes_mode: closes.in?(%w[before after]) ? "custom" : (closes == "end" ? "event_end" : "event_start"),
        closes_offset_value: closes == "after" ? -hours : (closes == "before" ? hours : 0), closes_offset_unit: "hours",
        closes_hours_before: closes == "before" ? hours : 0, closes_minutes_offset: 0,
        pre_registration_mode: params[:early].in?(SignUpForm.pre_registration_modes.values) ? params[:early] : "disabled",
        pre_registration_window_value: params[:early_days].to_i.clamp(1, 365), pre_registration_window_unit: "days"
      )
      save_and_time!
    end

    def update_changes
      @sign_up_form.assign_attributes(
        allow_edit: params[:allow_edit] == "1", edit_cutoff_hours: params[:edit_hours].to_i.clamp(0, 24 * 30),
        allow_cancel: params[:allow_cancel] == "1", cancel_cutoff_hours: params[:cancel_hours].to_i.clamp(0, 24 * 30)
      )
      save_and_time!
    end

    def update_holding
      SignUpForm.transaction do
        if params[:hold] == "1"
          interval = params[:every].to_i.clamp(2, 20)
          holdout = @sign_up_form.sign_up_form_holdouts.find_or_initialize_by(holdout_type: "every_n")
          holdout.update!(holdout_value: interval, reason: params[:reason].to_s.squish.presence || "Held for walk-ins")
        else
          @sign_up_form.sign_up_form_holdouts.destroy_all
          # Each holdout re-applies the others as it goes, itself among them
          # while the list is still loaded: cleared again once all are gone.
          @sign_up_form.sign_up_form_holdouts.reset
          @sign_up_form.apply_holdouts!
        end
        @sign_up_form.update!(holdback_visible: params[:holdback_visible] == "1")
      end
      saved
    end

    # What the form says: its name and the words before and after.
    def update_questions
      return again("Enter a name.") if params[:name].to_s.squish.blank?

      @sign_up_form.update!(name: params[:name].to_s.squish, instruction_text: params[:instruction_text], success_text: params[:success_text])
      saved
    end

    def update_emails
      @sign_up_form.update!(notify_on_registration: params[:notify_on_registration] == "1")
      saved
    end

    def save_and_time!
      SignUpForm.transaction do
        @sign_up_form.save!
        SlotManagementService.new(@sign_up_form).recalculate_instance_timings!
      end
      saved
    end

    def saved(words = "#{SECTIONS[@section]} was saved.")
      redirect_to manage_settings_section_signups_form_path(@production, @sign_up_form, section: @section), notice: words
    end

    def again(words)
      flash.now[:alert] = words
      @sign_up_form.restore_attributes
      load_section
      render :show, status: :unprocessable_content
    end

    # A change that takes someone's spot: the same section, with a window
    # saying who, and the same answers sent again once confirmed.
    def ask(kind, **details)
      @ask = { kind: kind, **details }
      load_section
      render :show, status: :unprocessable_content
    end

    def load_section
      case @section
      when "dates"
        @dates = @production.shows.where(canceled: false).where("date_and_time > ?", Time.current).order(:date_and_time).limit(120).to_a
        @kinds = (@dates.map(&:event_type) | Array(@sign_up_form.event_type_filter)).compact.uniq
      when "questions"
        # The window offers the kinds of question this form's answers keep
        # (a file upload among them), so the new question knows its form.
        @question = Question.new(questionable: @sign_up_form)
        @questions = @sign_up_form.questions.order(:position)
      end
    end

    def set_section
      @section = params[:section].presence || "dates"
      redirect_to manage_settings_signups_form_path(@production, @sign_up_form) unless SECTIONS.key?(@section)
    end

    def set_sign_up_form
      return redirect_to(select_organization_path, alert: "Please select an organization first.") unless Current.organization

      @production = Current.organization.productions.find(params[:production_id])
      sync_current_production(@production)
      @sign_up_form = @production.sign_up_forms.find(params[:id])
    end
  end
end
