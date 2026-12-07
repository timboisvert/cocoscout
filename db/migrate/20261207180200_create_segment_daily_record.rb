# frozen_string_literal: true

# A segment's daily record (SegmentRecord): who is in it as of the last
# count, with the day each person joined, and one row per day with the
# day's size and how many joined and left. It is what "41 joined, 17 left"
# and "In it since" on a segment's page are read from.
class CreateSegmentDailyRecord < ActiveRecord::Migration[8.1]
  def change
    create_table :segment_members do |t|
      t.references :segment, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :follower, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.date :since, null: false
      t.index %i[segment_id follower_id], unique: true, name: "index_segment_members_unique"
      t.index :follower_id
    end

    create_table :segment_days do |t|
      t.references :segment, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.date :day, null: false
      t.integer :size, null: false, default: 0
      t.integer :joined_count, null: false, default: 0
      t.integer :left_count, null: false, default: 0
      t.index %i[segment_id day], unique: true, name: "index_segment_days_unique"
    end
  end
end
