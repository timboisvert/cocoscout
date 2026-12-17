# frozen_string_literal: true

# Someone who matches a pool that fills itself, and was taken out of it.
class TalentPoolLeftOut < ApplicationRecord
  belongs_to :talent_pool
  belongs_to :person

  validates :person_id, uniqueness: { scope: :talent_pool_id }
end
