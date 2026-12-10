# frozen_string_literal: true

class AuditionCycle < ApplicationRecord
  # Invitations made final put each audition on its person's own calendar.
  include KeptOnPersonalCalendars

  def personal_calendar_whose = { audition_cycle_id: id }
  def personal_calendar_change? = saved_change_to_finalize_audition_invitations?

  has_many :audition_requests, dependent: :destroy
  has_many :access_needs, dependent: :destroy
  has_many :audition_sessions, dependent: :destroy
  has_many :questions, as: :questionable, dependent: :destroy
  has_many :email_groups, dependent: :destroy
  has_many :audition_email_assignments, dependent: :destroy
  has_many :audition_reviewers, dependent: :destroy
  has_many :reviewer_people, through: :audition_reviewers, source: :person
  # NOTE: cast_assignment_stages are deleted via Production before_destroy callback
  # to avoid foreign key constraint issues with casts
  has_many :cast_assignment_stages

  # Count of non-archived requests, from memory when the association is
  # preloaded (list pages) instead of a COUNT per cycle.
  def active_audition_requests_count
    if audition_requests.loaded?
      audition_requests.count { |r| r.archived_at.nil? }
    else
      audition_requests.active.count
    end
  end

  scope :listed, -> { where(listed_in_directory: true) }
  scope :currently_open, -> { where(active: true, form_reviewed: true, paused_at: nil).where("opens_at <= ?", Time.current).where("closes_at IS NULL OR closes_at > ?", Time.current) }

  has_rich_text :instruction_text
  has_rich_text :video_field_text
  has_rich_text :success_text

  belongs_to :production

  # Collecting show & event availability is on by default for every new cycle,
  # in every sign-up mode. Overrides the (legacy false) DB column default at the
  # Rails layer so we don't need a migration; explicit assignment still wins.
  attribute :include_availability_section, :boolean, default: true

  validates :opens_at, presence: true
  validate :form_must_be_reviewed_before_opening
  validate :closes_at_after_opens_at
  validate :only_one_active_per_production

  # Set default for reviewer_access_type
  after_initialize :set_default_reviewer_access_type, if: :new_record?

  # Cache invalidation
  after_commit :invalidate_caches

  # Keep the enum for now (for backward compatibility during transition)
  # but also provide new boolean-based methods
  enum :audition_type, {
    in_person: "in_person",
    video_upload: "video_upload"
  }

  # How performers get into this cycle:
  #   curated – the full pipeline: people apply (AuditionRequest), the team
  #             reviews/votes, then managers schedule them into sessions.
  #   open    – open-mic style: the org publishes session slots and performers
  #             book an open slot themselves at sign-up. No application, voting,
  #             availability step, or manual scheduling — the booked slot IS the
  #             audition.
  enum :signup_mode, { curated: "curated", open: "open" }, default: "curated", prefix: :signup_mode

  # New boolean-based methods that should be used going forward
  # These check the new columns, with fallback to the enum for existing records
  def accepts_video_submissions?
    allow_video_submissions
  end

  def accepts_in_person_auditions?
    allow_in_person_auditions
  end

  def video_only?
    allow_video_submissions && !allow_in_person_auditions
  end

  def hybrid_auditions?
    allow_video_submissions && allow_in_person_auditions
  end

  # No audition sessions to put people in: a video-only cycle, or an
  # open-ended one that never set any up (Tim, 2026-11-17). Its decisions come
  # straight from the sign-ups: the casting board lists everyone who sent a
  # request, and each request can be decided (and the person notified) on
  # its own page instead of waiting for the board's Finalize & notify.
  def decided_from_requests?
    video_only? || audition_sessions.none?
  end

  # Validation: at least one format must be enabled
  validate :at_least_one_audition_format

  serialize :availability_show_ids, type: Array, coder: YAML

  # Auto-sync availability_show_ids: add new future shows, remove past shows
  def sync_availability_shows!
    return unless include_availability_section
    return if availability_show_ids.blank? # nil/empty means "all shows" — no sync needed

    future_show_ids = production.shows.where("date_and_time >= ?", Time.current).pluck(:id)
    current_ids = availability_show_ids.map(&:to_i)

    # Keep only shows still in the future
    synced_ids = current_ids & future_show_ids

    # Auto-add shows created after the cycle was last updated
    new_shows = production.shows.where("date_and_time >= ? AND created_at > ?", Time.current, updated_at).pluck(:id)
    synced_ids = (synced_ids + new_shows).uniq

    if synced_ids.sort != current_ids.sort
      update!(availability_show_ids: synced_ids)
    end
  end

  def production_name
    production.name
  end

  def counts
    Rails.cache.fetch([ "audition_cycle_counts_v4", id, audition_requests.maximum(:updated_at)&.to_i ],
                      expires_in: 2.minutes) do
      # Count scheduled vs not scheduled for in-person, or cast vs not cast for video upload
      scheduled_count = audition_sessions.joins(:auditions).distinct.count("auditions.auditionable_id")
      cast_count = cast_assignment_stages.count

      {
        total: audition_requests.active.count,
        scheduled: scheduled_count,
        cast: cast_count
      }
    end
  end

  # :paused is an open cycle a manager has paused: its dates are untouched
  # (an open-ended one stays open-ended), and nobody new can send a request
  # until it's resumed.
  def timeline_status
    if opens_at > Time.current
      :upcoming
    elsif closes_at.present? && closes_at <= Time.current
      :closed
    elsif paused_at.present?
      :paused
    else
      :open
    end
  end

  def paused?
    timeline_status == :paused
  end

  # Whether someone can send a request right now: inside the window, not
  # paused, with the form published, and the cycle not archived (an archived
  # cycle with no close date used to keep taking requests).
  def accepting_requests?
    active && form_reviewed && timeline_status == :open
  end

  def editable_by_talent?
    # Can only edit if:
    # - The cycle is active (not archived)
    # - The form has been reviewed/validated
    # - Current time is after opens_at and before closes_at (if closes_at is set)
    active && form_reviewed && timeline_status == :open
  end

  def respond_url
    if Rails.env.development?
      "http://localhost:3000/a/#{token}"
    else
      "https://www.cocoscout.com/a/#{token}"
    end
  end

  def form_must_be_reviewed_before_opening
    # If the audition has already started and form isn't reviewed, it should be hidden/inactive
    # (same as if it wasn't opened yet). This doesn't prevent saving the checkbox value though.
    # That's a display/UX concern, not a validation concern.
  end

  def closes_at_after_opens_at
    return unless opens_at.present? && closes_at.present? && closes_at <= opens_at

    errors.add(:closes_at, "must be after the opening date and time")
  end

  def only_one_active_per_production
    return unless active && production_id.present?

    existing = AuditionCycle.where(production_id: production_id, active: true)
                            .where.not(id: id)
                            .exists?
    return unless existing

    errors.add(:active, "can only have one active audition cycle per production")
  end

  def reviewer_count
    access_type = reviewer_access_type.presence || "managers"
    case access_type
    when "managers"
      # Count global managers/viewers + production-level managers/viewers
      global_user_ids = production.organization.organization_roles.where(company_role: %w[manager viewer]).pluck(:user_id)
      production_user_ids = production.production_permissions.where(role: %w[manager viewer]).pluck(:user_id)
      (global_user_ids + production_user_ids).uniq.count
    when "all"
      # Count all effective talent pool members (may include shared pool)
      production.effective_talent_pool&.people&.count || 0
    when "specific"
      # Count specifically assigned reviewers
      audition_reviewers.count
    else
      0
    end
  end

  private

  def set_default_reviewer_access_type
    self.reviewer_access_type ||= "managers"
  end

  def at_least_one_audition_format
    return if allow_video_submissions || allow_in_person_auditions

    errors.add(:base, "You must enable at least one audition format (video submissions or in-person auditions)")
  end

  def invalidate_caches
    # NOTE: counts cache uses key versioning with audition_requests.maximum(:updated_at)
    # so it auto-invalidates when requests change. We just need to clear production dashboard.
    Rails.cache.delete("production_dashboard_#{production_id}") if production_id
  end
end
