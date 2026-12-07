# frozen_string_literal: true

# A follower who was in a segment at its last daily count, and the day
# that follower joined it (SegmentRecord).
class SegmentMember < ApplicationRecord
  belongs_to :segment
  belongs_to :follower
end
