# frozen_string_literal: true

# What was decided about one person in one audition (Tim, 2026-12-19): the
# talent pools it put them in and the dates and parts it cast them in, or
# Not this time. Pools and casting change when it is saved (AuditionDecide);
# the person hears about it only from Notify, which sets notified_at.
class AuditionDecision < ApplicationRecord
  belongs_to :audition_cycle
  belongs_to :person
  belongs_to :decided_by, class_name: "User", optional: true
  has_many :audition_decision_pools, dependent: :delete_all
  has_many :talent_pools, through: :audition_decision_pools
  has_many :audition_decision_casts, dependent: :delete_all

  enum :outcome, { chosen: "chosen", not_this_time: "not_this_time" }, validate: true

  validates :person_id, uniqueness: { scope: :audition_cycle_id }

  scope :to_notify, -> { where(notified_at: nil) }

  def notified?
    notified_at.present?
  end

  # Whether Notify has anything to tell them: a pool, a date, or Not this time.
  def news?
    not_this_time? || audition_decision_pools.any? || audition_decision_casts.any?
  end
end
