# frozen_string_literal: true

# A production that may use a pool kept for chosen productions. Whether it
# does is a TalentPoolShare.
class TalentPoolProduction < ApplicationRecord
  belongs_to :talent_pool
  belongs_to :production

  validates :production_id, uniqueness: { scope: :talent_pool_id }
  validate :same_organization

  private

  def same_organization
    return unless talent_pool && production
    return if talent_pool.organization_id == production.organization_id

    errors.add(:production, "must belong to the pool's organization")
  end
end
