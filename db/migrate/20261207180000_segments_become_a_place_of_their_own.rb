# frozen_string_literal: true

# Segments, a place of their own (the Newsletters redesign, 2026-12-07).
#
# A starter is an ordinary segment that every organization begins with
# (SegmentStarters): `starter_key` says which one it is, so "Put the starters
# back" restores only the ones that were removed. `segment_starters_at` on
# the organization says its starters were made once, so removing one never
# brings it back by itself.
#
# `rule_changed_at` is when the segment's rule last changed: its daily
# record (SegmentRecord) starts again from there.
class SegmentsBecomeAPlaceOfTheirOwn < ActiveRecord::Migration[8.1]
  def change
    add_column :segments, :starter_key, :string
    add_column :segments, :rule_changed_at, :datetime
    add_index :segments, %i[organization_id starter_key], unique: true, where: "starter_key IS NOT NULL",
              name: "index_segments_one_starter_per_organization"
    add_column :organizations, :segment_starters_at, :datetime
  end
end
