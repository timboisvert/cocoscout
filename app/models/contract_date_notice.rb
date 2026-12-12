# frozen_string_literal: true

# One date on a signed contract that the organization moved, canceled,
# removed, or brought back, waiting for the contractor's side to be notified
# (ContractDateNotices). The changes made in one request share a batch, and a
# date changed twice in one batch is one row: from where it was to where it
# ended up. notified_at is set once the batch is sent.
class ContractDateNotice < ApplicationRecord
  KINDS = %w[moved canceled removed restored].freeze

  belongs_to :organization
  belongs_to :contract
  belongs_to :show, optional: true
  belongs_to :changed_by_user, class_name: "User", optional: true

  validates :kind, inclusion: { in: KINDS }
  validates :batch, :was_starts_at, presence: true

  scope :pending, -> { where(notified_at: nil) }
end
