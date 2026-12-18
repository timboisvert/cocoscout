# frozen_string_literal: true

# Someone cast in a role for a production's whole run, or its cover
# (WholeRun). One person is one or the other for a role, never both.
class RunCast < ApplicationRecord
  belongs_to :production
  belongs_to :role
  belongs_to :person

  scope :cast, -> { where(cover: false) }
  scope :covers, -> { where(cover: true) }

  validates :person_id, uniqueness: { scope: :role_id }
end
