# frozen_string_literal: true

# The New sign-up window (1.5.3): its choices and what it makes. One window
# in place of the seven-step wizard: a name, a production, one date or every
# date of a kind, a number of spots or an open list, and whether people
# choose a spot or get the next one. Everything else starts as most sign-ups
# have it and is changed in the sign-up's Settings.
class NewSignUp
  OPEN_LIST_UNLIMITED = 999_999
  OPENS_DAYS_BEFORE = 7

  attr_reader :errors, :values

  # only: the productions a page offers (the Sign-ups home's), kept to
  # those this person can add a sign-up to.
  def initialize(user, production_id: nil, only: nil)
    @user = user
    @only = only && Array(only).map { |one| one.respond_to?(:id) ? one.id : one.to_i }
    @production_id = production_id.presence&.to_i
    @errors = []
    @values = {}
  end

  # The productions this person can add a sign-up to.
  def productions
    @productions ||= @user.accessible_productions.castable
                          .where(organization: Current.organization)
                          .order(:name).to_a
                          .select { |production| (@only.nil? || @only.include?(production.id)) && (by_role? || @user.manager_for_production?(production)) }
  end

  # A team role that manages Sign-ups adds them to any production.
  def by_role?
    return @by_role if defined?(@by_role)

    @by_role = OrganizationAccess.allows?(@user, Current.organization, :signups, :manage)
  end

  def production
    productions.find { |one| one.id == @production_id } || productions.first
  end

  # What the window offers for each production: the kinds of dates it has
  # coming up and the dates themselves.
  def choices
    @choices ||= productions.to_h do |one|
      shows = one.shows.where(canceled: false).where("date_and_time > ?", Time.current).order(:date_and_time).limit(120).to_a
      kinds = shows.map(&:event_type).compact.uniq.map { |kind| [ EventTypes.labels[kind.to_s] || kind.to_s.humanize, kind ] }
      dates = shows.map { |show| [ "#{show.date_and_time.strftime('%A, %B %-d')} · #{show.date_and_time.strftime('%-l:%M %p').strip}", show.id ] }
      [ one.id, { name: "#{one.name} sign-ups", kinds: kinds, dates: dates } ]
    end
  end

  def value(key, default = nil) = @values.key?(key) ? @values[key] : default

  def create(params)
    @values = params.to_h.symbolize_keys
    @production_id = @values[:production_id].presence&.to_i
    chosen = productions.find { |one| one.id == @production_id }
    return fail!("Choose a production.") unless chosen

    name = @values[:name].to_s.squish.presence || "#{chosen.name} sign-ups"
    form = chosen.sign_up_forms.new(defaults.merge(name: name))
    one_date!(form, chosen) || every_date!(form)
    spots!(form)
    return nil if errors.any?

    form.slot_selection_mode = form.slot_generation_mode == "open_list" || @values[:selection] == "next" ? "auto_assign" : "choose_slot"
    SignUpForm.transaction do
      form.save!
      form.generate_url_slug!
      form.generate_short_code!
      SlotManagementService.new(form).provision_initial_slots!
      UpdateSignUpStatusesJob.new.refresh(form.sign_up_form_instances)
    end
    form
  rescue ActiveRecord::RecordInvalid => e
    fail!(e.record.errors.full_messages.to_sentence)
  end

  # "7 days before each date", for the notice after it's made.
  def opening_words(form)
    "#{form.opens_days_before} #{'day'.pluralize(form.opens_days_before)} before #{form.repeated? ? 'each date' : 'the date'}"
  end

  private

  def defaults
    { active: true, require_login: true, schedule_mode: "relative", opens_days_before: OPENS_DAYS_BEFORE,
      opens_hours_before: 0, opens_minutes_before: 0, closes_mode: "event_start", closes_minutes_offset: 0,
      registrations_per_person: 1, allow_edit: true, allow_cancel: true, slot_capacity: 1,
      pre_registration_mode: "producers_only", pre_registration_window_value: 45, pre_registration_window_unit: "days",
      hide_registrations_mode: "event_start" }
  end

  def one_date!(form, production)
    return false unless @values[:dates] == "one"

    show = production.shows.where(canceled: false).find_by(id: @values[:show_id])
    return fail!("Choose the date.") || true unless show

    form.scope = "single_event"
    form.show = show
    true
  end

  def every_date!(form)
    form.scope = "repeated"
    kind = @values[:event_type].presence
    if kind && kind != "all"
      form.event_matching = "event_types"
      form.event_type_filter = [ kind ]
    else
      form.event_matching = "all"
    end
  end

  def spots!(form)
    if @values[:spots] == "open"
      form.slot_generation_mode = "open_list"
      form.slot_count = OPEN_LIST_UNLIMITED
    else
      count = @values[:spot_count].to_i
      return fail!("Enter how many spots each date has, from 1 to 100.") unless count.between?(1, 100)

      form.slot_generation_mode = "numbered"
      form.slot_count = count
      hold!(form)
    end
  end

  # One spot in every few held back for walk-ins, as Settings, Holding spots
  # back, does; the spots are made with it.
  def hold!(form)
    return unless @values[:hold] == "1"

    form.sign_up_form_holdouts.build(holdout_type: "every_n", holdout_value: @values[:hold_every].to_i.clamp(2, 20), reason: "Held for walk-ins")
  end

  def fail!(words)
    @errors << words
    nil
  end
end
