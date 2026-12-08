# frozen_string_literal: true

# One day of a segment's record: how many were in it, and how many joined
# and left since the day before (SegmentRecord).
class SegmentDay < ApplicationRecord
  belongs_to :segment
end
