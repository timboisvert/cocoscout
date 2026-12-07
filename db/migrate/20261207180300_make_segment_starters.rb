# frozen_string_literal: true

# Every organization that exists gets the six starter segments
# (SegmentStarters): Everyone, Came to a show, Regulars, Hasn't been back,
# First time lately, and New since your last email. An organization made
# after this gets them as it is made. Safe to run twice: an organization
# whose starters were already made is left alone.
class MakeSegmentStarters < ActiveRecord::Migration[8.1]
  def up
    Organization.reset_column_information
    Segment.reset_column_information
    SegmentStarters.make_for_ids!(select_values("SELECT id FROM organizations WHERE segment_starters_at IS NULL ORDER BY id").map(&:to_i))
  end

  def down
    # The starters stay: by now they may have been changed or written to.
  end
end
