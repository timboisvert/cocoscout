# frozen_string_literal: true

class AuditionRequest < ApplicationRecord
  belongs_to :audition_cycle
  belongs_to :requestable, polymorphic: true
  has_many :answers, dependent: :destroy
  has_many :auditions, dependent: :destroy
  has_many :audition_session_availabilities, as: :available_entity, dependent: :destroy
  has_many :audition_request_votes, dependent: :destroy

  # Their choice: in person or video (AuditionCycle auditions_by "choice").
  enum :auditioning_by, { in_person: "in_person", video: "video" }, prefix: :auditioning_by, validate: { allow_nil: true }

  validates :video_url, presence: true, if: :video_required?
  validates :auditioning_by, presence: true, if: -> { audition_cycle&.auditions_by_choice? }

  # Whether this request must carry a video: the audition is by video, in
  # person asks for one, or they chose video.
  def video_required?
    return false unless audition_cycle

    audition_cycle.video_required? || (audition_cycle.auditions_by_choice? && auditioning_by_video?)
  end

  # Whether they audition in person (invited to a session, or booking one).
  def in_person?
    cycle = audition_cycle
    cycle.auditions_by_in_person? || cycle.auditions_by_self_booked? || (cycle.auditions_by_choice? && auditioning_by_in_person?)
  end

  # The decision about them in this audition, if one was saved.
  def decision
    @decision ||= AuditionDecision.find_by(audition_cycle_id: audition_cycle_id, person_id: requestable_id) if requestable_type == "Person"
  end

  # Scopes for archived/active requests
  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }

  # Cache invalidation - when request changes, invalidate the counts cache
  after_commit :invalidate_cycle_caches, on: %i[create update destroy]

  # Archive methods
  def archived?
    archived_at.present?
  end

  def archive!
    update!(archived_at: Time.current)
  end

  def unarchive!
    update!(archived_at: nil)
  end

  # Helper method for backward compatibility - auditions are always for individual people
  def person
    requestable if requestable_type == "Person"
  end

  def display_name
    requestable.name
  end

  def next
    audition_cycle.audition_requests.active.where("created_at > ?", created_at).order(created_at: :asc).first
  end

  def previous
    audition_cycle.audition_requests.active.where("created_at < ?", created_at).order(created_at: :desc).first
  end

  # The other requests in this cycle the user hasn't voted on yet.
  def others_unvoted_by(user)
    audition_cycle.audition_requests.active
                  .where.not(id: id)
                  .where.not(id: AuditionRequestVote.where(user: user).select(:audition_request_id))
  end

  # The next request the user hasn't voted on: after this one, then
  # wrapping to the start of the cycle. Nil once they've voted on them all.
  def next_unvoted_for(user)
    unvoted = others_unvoted_by(user)
    unvoted.where("created_at > ?", created_at).order(created_at: :asc).first ||
      unvoted.order(created_at: :asc).first
  end

  # Vote helper methods
  def vote_for(user)
    audition_request_votes.find_by(user: user)
  end

  def vote_counts
    @vote_counts ||= {
      yes: audition_request_votes.yes.count,
      no: audition_request_votes.no.count,
      maybe: audition_request_votes.maybe.count
    }
  end

  def votes_with_comments
    audition_request_votes.includes(user: :default_person).where.not(comment: [ nil, "" ]).order(created_at: :desc)
  end

  private

  def invalidate_cycle_caches
    return unless audition_cycle_id

    # NOTE: audition_cycle_counts uses key versioning with audition_requests.maximum(:updated_at)
    # so it auto-invalidates when this request's updated_at changes
    # Just invalidate production dashboard
    Rails.cache.delete("production_dashboard_#{audition_cycle.production_id}") if audition_cycle&.production_id
  end
end
