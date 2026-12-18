# frozen_string_literal: true

# "Only people who are good for ...": what someone in a pool this production
# uses has to be good for. Its own pool is its own choice, and isn't held to it.
class ProductionGoodFor < ApplicationRecord
  belongs_to :production
  belongs_to :casting_label

  validates :casting_label_id, uniqueness: { scope: :production_id }
end
