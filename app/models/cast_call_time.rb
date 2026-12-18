# frozen_string_literal: true

# One person's own call for one date: the earliest they are needed, however
# many acts they are in (Tim, 2026-12-18). Without one, the date's call time
# is theirs. Kept as minutes of the day, like a spot's times (SpotTimes).
class CastCallTime < ApplicationRecord
  belongs_to :show
  belongs_to :person

  validates :minute, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than: 1440 }
  validates :person_id, uniqueness: { scope: :show_id }
end
