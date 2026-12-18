# frozen_string_literal: true

# Part of what a pool that fills itself looks for.
class TalentPoolLabel < ApplicationRecord
  belongs_to :talent_pool
  belongs_to :casting_label

  validates :casting_label_id, uniqueness: { scope: :talent_pool_id }
end
