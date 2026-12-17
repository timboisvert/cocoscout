# frozen_string_literal: true

# A production casts from this pool, besides its own.
class TalentPoolShare < ApplicationRecord
  belongs_to :talent_pool
  belongs_to :production

  validates :talent_pool_id, uniqueness: { scope: :production_id }
  validate :same_organization

  private

  def same_organization
    return unless talent_pool && production
    return if talent_pool.organization_id == production.organization_id

    errors.add(:production, "must belong to the same organization as the talent pool")
  end
end
