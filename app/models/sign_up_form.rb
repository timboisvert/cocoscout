# frozen_string_literal: true

class SignUpForm < ApplicationRecord
  belongs_to :production
  belongs_to :show, optional: true

  # A form has a date (an instance) for its one date, or for each date of
  # its kind; each date has its spots.
  has_many :sign_up_form_instances, dependent: :destroy
  # Dates chosen one by one (event_matching "manual"): never used, and no
  # longer offered (1.5.3). Kept so a move to another production clears them.
  has_many :sign_up_form_shows, dependent: :destroy

  # Every spot of every date (each also belongs to its instance).
  has_many :sign_up_slots, -> { order(:position) }, dependent: :destroy
  has_many :sign_up_form_holdouts, dependent: :destroy
  has_many :sign_up_registrations, through: :sign_up_slots

  # Questions use polymorphic questionable association
  has_many :questions, as: :questionable, dependent: :destroy
  accepts_nested_attributes_for :questions, reject_if: :all_blank, allow_destroy: true

  # Rich text for instructions
  has_rich_text :instruction_text
  has_rich_text :success_text

  # Sync instance when show changes for single_event forms
  after_save :sync_single_event_instance_show, if: :saved_change_to_show_id?

  validates :name, presence: true
  # One date, or every date of a kind (1.5.3: the General Waitlist, timed,
  # named, and single-capacity spots, and the queue the team placed people
  # from were never used and are gone; their columns stay until a later
  # release drops them).
  validates :scope, presence: true, inclusion: { in: %w[single_event repeated] }
  validates :event_matching, inclusion: { in: %w[all event_types] }, allow_nil: true
  validates :slot_generation_mode, inclusion: { in: %w[numbered open_list] }, allow_nil: true
  validates :slot_selection_mode, inclusion: { in: %w[choose_slot auto_assign] }, allow_nil: true
  validates :url_slug, uniqueness: { scope: :production_id }, allow_blank: true
  validates :short_code, uniqueness: true, allow_blank: true

  # Default values
  attribute :scope, default: "single_event"
  attribute :event_matching, default: "all"
  attribute :slot_generation_mode, default: "numbered"
  attribute :slot_count, default: 10
  attribute :slot_prefix, default: "Slot"
  attribute :slot_capacity, default: 1
  attribute :slot_interval_minutes, default: 5
  attribute :registrations_per_person, default: 1
  attribute :slot_selection_mode, default: "choose_slot"
  attribute :allow_edit, default: true
  attribute :allow_cancel, default: true
  attribute :edit_cutoff_hours, default: 24
  attribute :cancel_cutoff_hours, default: 2
  attribute :show_registrations, default: false
  attribute :schedule_mode, default: "relative"
  attribute :opens_days_before, default: 7
  attribute :closes_hours_before, default: 2
  attribute :slot_hold_enabled, default: true
  attribute :slot_hold_seconds, default: 30

  scope :active, -> { where(active: true) }
  scope :inactive, -> { where(active: false) }
  scope :open, -> { where("opens_at IS NULL OR opens_at <= ?", Time.current) }
  scope :available, -> { active.open.not_closed }
  scope :repeated, -> { where(scope: "repeated") }
  scope :single_event, -> { where(scope: "single_event") }
  scope :archived, -> { where.not(archived_at: nil) }
  scope :not_archived, -> { where(archived_at: nil) }

  def archived?
    archived_at.present?
  end

  def archive!
    update!(archived_at: Time.current, active: false)
  end

  def unarchive!
    update!(archived_at: nil)
  end

  # Get the status service for this form - provides unified status/timing info
  # This is the ONLY way to get status information - no inline queries allowed
  def status_service
    @status_service ||= SignUpFormStatusService.new(self)
  end

  # Delegate to status service for the canonical status
  def current_status
    status_service.status
  end

  # Convenience methods that delegate to status service
  def accepting_registrations?
    current_status[:accepting_registrations]
  end

  # Scope helpers
  def single_event?
    scope == "single_event"
  end

  def repeated?
    scope == "repeated"
  end

  # Pre-registration mode enum
  enum :pre_registration_mode, {
    disabled: "disabled",
    producers_only: "producers_only",
    producers_and_talent: "producers_and_talent"
  }, prefix: :pre_reg

  # Check if pre-registration is available for a given show at current time
  def pre_registration_open_for?(show)
    return false if pre_reg_disabled?

    window = pre_registration_window
    show.date_and_time - window <= Time.current
  end

  # Get the pre-registration window as a duration
  def pre_registration_window
    case pre_registration_window_unit
    when "hours"
      pre_registration_window_value.hours
    when "days"
      pre_registration_window_value.days
    when "months"
      pre_registration_window_value.months
    else
      45.days
    end
  end

  # Can producers pre-register talent pool members?
  def allows_producer_pre_registration?
    pre_reg_producers_only? || pre_reg_producers_and_talent?
  end

  # Can talent pre-register themselves?
  def allows_talent_self_pre_registration?
    pre_reg_producers_and_talent?
  end

  # The General Waitlist is gone (1.5.3); the Sign-ups home asks this until
  # its own rewrite (on v1.5.3) stops. Take it out then.
  def shared_pool?
    false
  end

  # Slot selection mode helpers. The queue the team placed people from is
  # gone (1.5.3), so this is never true; the performer's pages ask it until
  # they are redrawn.
  def admin_assigns?
    false
  end

  def auto_assign?
    slot_selection_mode == "auto_assign"
  end

  def choose_slot?
    slot_selection_mode == "choose_slot"
  end

  # Event matching
  def matches_event?(show)
    case event_matching
    when "all"
      true
    when "event_types"
      return true if event_type_filter.blank?
      event_type_filter.include?(show.event_type)
    else
      false
    end
  end

  # Get all shows that match this form's event criteria
  def matching_shows
    return Show.none unless repeated?

    base_scope = production.shows.where(canceled: false).where("date_and_time > ?", Time.current)

    case event_matching
    when "all"
      base_scope
    when "event_types"
      return base_scope if event_type_filter.blank?
      base_scope.where(event_type: event_type_filter)
    else
      Show.none
    end
  end

  # Create an instance for a specific show
  def create_instance_for_show!(show)
    SlotManagementService.new(self).create_instance_for_show!(show)
  end

  # Calculate dates based on show time
  def calculate_opens_at(show)
    return nil unless schedule_mode == "relative" && opens_days_before.present?
    show.date_and_time - opens_days_before.days
  end

  def calculate_closes_at(show)
    return nil unless schedule_mode == "relative"

    case closes_mode
    when "event_start"
      # Close exactly when the event starts
      show.date_and_time
    when "custom"
      # Calculate based on offset value, unit, and before/after
      offset_seconds = case closes_offset_unit
      when "minutes" then closes_offset_value.minutes
      when "hours" then closes_offset_value.hours
      when "days" then closes_offset_value.days
      else closes_offset_value.hours
      end
      # Note: closes_before_after is stored but we use negative offset for "before"
      # For backwards compatibility, if closes_hours_before is set, use that
      if closes_offset_value.present? && closes_offset_value > 0
        show.date_and_time - offset_seconds
      elsif closes_hours_before.present?
        show.date_and_time - closes_hours_before.hours
      else
        show.date_and_time
      end
    when "never"
      # Never auto-close
      nil
    else
      # Fallback to legacy behavior
      return nil unless closes_hours_before.present?
      show.date_and_time - closes_hours_before.hours
    end
  end

  def calculate_edit_cutoff_at(show)
    return nil unless edit_cutoff_hours.present?
    closes_at = calculate_closes_at(show) || show.date_and_time
    closes_at - edit_cutoff_hours.hours
  end

  # Apply holdout rules to an instance's slots
  def apply_holdouts_to_instance!(instance)
    instance.sign_up_slots.update_all(is_held: false, held_reason: nil)

    sign_up_form_holdouts.each do |holdout|
      apply_holdout_to_slots(holdout, instance.sign_up_slots)
    end
  end

  def generate_url_slug!
    return if url_slug.present?
    base_slug = name.parameterize
    slug = base_slug
    counter = 1

    while SignUpForm.where(production_id: production_id, url_slug: slug).where.not(id: id).exists?
      slug = "#{base_slug}-#{counter}"
      counter += 1
    end

    update!(url_slug: slug)
  end

  def generate_short_code!
    return if short_code.present?

    ShortKeyService.generate_for!(self, type: :signup)
  end

  def short_url_path
    return nil unless short_code.present?
    "/s/#{short_code}"
  end

  # All upcoming instances for repeated forms
  def upcoming_instances
    sign_up_form_instances.upcoming.includes(:show)
  end

  # Available instances that are currently open
  def open_instances
    sign_up_form_instances.open_status.includes(:show)
  end

  # Apply holdout rules to every spot of every date
  def apply_holdouts!
    sign_up_slots.update_all(is_held: false, held_reason: nil)

    sign_up_form_holdouts.each do |holdout|
      apply_holdout_to_slots(holdout, sign_up_slots)
    end
  end

  # Calculate when registration names should be hidden for a given show
  # Returns nil if names should never be hidden, or a Time when they should be hidden
  def calculate_hide_registrations_at(show)
    return nil unless show_registrations
    return nil unless show&.date_and_time

    case hide_registrations_mode
    when "midnight_after"
      # Hide at midnight after the event (in the show's timezone or default)
      show.date_and_time.end_of_day
    else # "event_start" or default
      show.date_and_time
    end
  end

  # Check if registration names should currently be visible for a given show
  def registrations_visible_for_show?(show)
    return false unless show_registrations
    return true unless show&.date_and_time

    hide_at = calculate_hide_registrations_at(show)
    Time.current < hide_at
  end

  private

  def sync_single_event_instance_show
    return unless single_event?
    return unless show_id.present?

    # For single_event forms, update the instance's show to match the form's show
    instance = sign_up_form_instances.first
    return unless instance

    # Update instance show and recalculate timings
    service = SlotManagementService.new(self)
    instance.update!(
      show_id: show_id,
      opens_at: service.send(:calculate_opens_at, show),
      closes_at: service.send(:calculate_closes_at, show),
      edit_cutoff_at: service.send(:calculate_edit_cutoff_at, show),
      status: "initializing"
    )

    # Run status job to set correct status
    UpdateSignUpStatusesJob.perform_later
  end

  def apply_holdout_to_slots(holdout, slots)
    ordered_slots = slots.order(:position)
    case holdout.holdout_type
    when "first_n"
      ordered_slots.limit(holdout.holdout_value).update_all(is_held: true, held_reason: holdout.reason)
    when "last_n"
      ordered_slots.reverse_order.limit(holdout.holdout_value).update_all(is_held: true, held_reason: holdout.reason)
    when "every_n"
      ordered_slots.where("(position % ?) = 0", holdout.holdout_value).update_all(is_held: true, held_reason: holdout.reason)
    end
  end
end
