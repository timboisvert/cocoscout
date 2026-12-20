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
  # An audition deletes its own stages. A production's before_destroy did it
  # alone until 1.5.3, but an organization now deletes its auditions before
  # its productions, which then found no auditions and left the stages
  # holding their talent pools.
  has_many :cast_assignment_stages, dependent: :delete_all
  has_many :audition_decisions, dependent: :destroy

  # Count of non-archived requests, from memory when the association is
  # preloaded (list pages) instead of a COUNT per cycle.
  def active_audition_requests_count
    if audition_requests.loaded?
      audition_requests.count { |r| r.archived_at.nil? }
    else
      audition_requests.active.count
    end
  end

  # Still its production's audition: not archived, and not closed.
  scope :holding_production, -> { where(active: true).where("closes_at IS NULL OR closes_at > ?", Time.current) }
  scope :listed, -> { where(listed_in_directory: true) }
  scope :currently_open, -> { where(active: true, form_reviewed: true, paused_at: nil).where("opens_at <= ?", Time.current).where("closes_at IS NULL OR closes_at > ?", Time.current) }

  has_rich_text :instruction_text
  has_rich_text :video_field_text
  has_rich_text :success_text

  # A production's audition, or the whole organization's (no production):
  # its decisions fill talent pools or cast in any of its shows.
  belongs_to :organization
  belongs_to :production, optional: true
  before_validation { self.organization ||= production&.organization }

  # Collecting show & event availability is on by default for every new cycle,
  # in every sign-up mode. Overrides the (legacy false) DB column default at the
  # Rails layer so we don't need a migration; explicit assignment still wins.
  attribute :include_availability_section, :boolean, default: true

  validates :opens_at, presence: true
  validate :form_must_be_reviewed_before_opening
  validate :closes_at_after_opens_at
  validate :only_one_active_per_production
  # The database keeps one active audition to a production, so the closed
  # ones step aside (active: false reads as closed everywhere) when another
  # takes the production.
  before_save :closed_auditions_step_aside, if: -> { active && production_id.present? && !closed_for_good? }

  # A new audition with sessions asks which sessions people can come to,
  # until its Form says otherwise.
  before_create { self.include_audition_availability_section = true if (auditions_by_in_person? || auditions_by_choice?) && !include_audition_availability_section_changed? }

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

  # How people audition (Tim, 2026-12-19), one of five:
  #   request      their request is enough: decided from it, no sessions
  #   video        the video is the audition, no sessions
  #   in_person    sessions, and the team invites people into them
  #   choice       each person chooses in person or video on the form
  #   self_booked  the form lists the sessions with room; choosing one books it
  # In person can ask for a video with the request too (video_with_request).
  AUDITIONS_BY = %w[request video in_person choice self_booked].freeze
  enum :auditions_by, AUDITIONS_BY.index_by(&:itself), prefix: :auditions_by, validate: true
  enum :video_with_request, { not_asked: "not_asked", optional: "optional", required: "required" },
       prefix: :video_with_request, validate: true

  # The switches the release before this one read, kept in step until a
  # later release drops them.
  enum :signup_mode, { curated: "curated", open: "open" }, default: "curated", prefix: :signup_mode
  before_validation :keep_the_old_switches

  # Whether someone can audition in person: invited into a session, or by
  # choosing one.
  def in_person_possible?
    auditions_by_in_person? || auditions_by_choice? || auditions_by_self_booked?
  end

  # Sessions are made for it (and appear in its sections).
  def has_sessions?
    in_person_possible?
  end

  # Whether the form asks for a video link, and whether it must be there.
  # For Their choice it is required of those who choose video.
  def asks_for_video?
    auditions_by_video? || auditions_by_choice? || !video_with_request_not_asked?
  end

  def video_required?
    # Required wherever the audition asks for a video with the request and
    # says it must come: "Their request is enough" too.
    auditions_by_video? || (!auditions_by_choice? && video_with_request_required?)
  end

  def accepts_video_submissions?
    asks_for_video?
  end

  def accepts_in_person_auditions?
    in_person_possible?
  end

  def video_only?
    auditions_by_video?
  end

  def hybrid_auditions?
    auditions_by_choice?
  end

  # Decided from the requests themselves: nobody is invited to a session.
  def decided_from_requests?
    auditions_by_request? || auditions_by_video? || audition_sessions.none?
  end

  # The production's name, or the organization's for its own audition.
  def owner_name
    production&.name || organization.name
  end

  # What the audition is called everywhere: its own name, or "Comic-Tease!
  # auditions". Never "audition cycle" (Tim, 2026-12-19).
  def display_name
    name.presence || "#{owner_name} auditions"
  end

  # How people audition, in a few words for lists.
  def how_words
    case auditions_by
    when "request" then "Their request is enough"
    when "video" then "By video"
    when "in_person" then "In person"
    when "choice" then "In person or by video"
    when "self_booked" then "They choose a session"
    end
  end


  serialize :availability_show_ids, type: Array, coder: YAML

  # Auto-sync availability_show_ids: add new future shows, remove past shows
  def sync_availability_shows!
    return unless include_availability_section
    return if availability_show_ids.blank? # nil/empty means "all shows" — no sync needed

    return if production.nil?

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
    owner_name
  end

  # :paused is an open cycle a manager has paused: its dates are untouched
  # (an open-ended one stays open-ended), and nobody new can send a request
  # until it's resumed.
  def closed_for_good? = closes_at.present? && closes_at <= Time.current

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
    # One audition at a time for a production: a closed one no longer
    # holds it, so the next can be made without deleting the last.
    return unless active && production_id.present? && !closed_for_good?
    return unless new_record? || will_save_change_to_active? || will_save_change_to_production_id? || will_save_change_to_closes_at?

    return unless AuditionCycle.holding_production.where(production_id: production_id).where.not(id: id).exists?

    errors.add(:base, "#{production.name} already has an audition. Close that one first.")
  end

  def closed_auditions_step_aside
    AuditionCycle.where(production_id: production_id, active: true).where.not(id: id)
                 .where("closes_at <= ?", Time.current).update_all(active: false)
  end

  def reviewer_count
    access_type = reviewer_access_type.presence || "managers"
    return audition_reviewers.count if production.nil? && access_type != "managers"

    case access_type
    when "managers"
      # Count global managers/viewers + production-level managers/viewers
      global_user_ids = organization.organization_roles.where(company_role: %w[manager viewer]).pluck(:user_id)
      production_user_ids = production.nil? ? [] : production.production_permissions.where(role: %w[manager viewer]).pluck(:user_id)
      (global_user_ids + production_user_ids).uniq.count
    when "all"
      # Everyone the production casts from
      production.cast_from_ids.size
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

  def keep_the_old_switches
    self.allow_video_submissions = asks_for_video?
    self.allow_in_person_auditions = in_person_possible? || auditions_by_request?
    self.signup_mode = auditions_by_self_booked? ? "open" : "curated"
    self.audition_type = auditions_by_video? ? "video_upload" : "in_person"
  end

  def invalidate_caches
    # NOTE: counts cache uses key versioning with audition_requests.maximum(:updated_at)
    # so it auto-invalidates when requests change. We just need to clear production dashboard.
    Rails.cache.delete("production_dashboard_#{production_id}") if production_id
  end
end
