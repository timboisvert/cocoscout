# frozen_string_literal: true

# A show a performer is in that they add themselves (Tim, 2026-12-16): one
# that isn't cast on CocoScout, anywhere, at a shared venue. One record per
# show, and one row per person who says they are in it. show: the date is an
# organization's on CocoScout, so its name, time, and tickets come from there.
class CreateOutsideShows < ActiveRecord::Migration[8.1]
  def change
    create_table :outside_shows do |t|
      t.string :name, null: false, limit: 120
      t.references :venue, null: false, foreign_key: true
      t.string :room_name, limit: 80
      t.datetime :starts_at, null: false
      t.string :tickets_url, limit: 500
      t.references :show, foreign_key: { on_delete: :nullify }, index: { unique: true }
      t.references :added_by_person, foreign_key: { to_table: :people, on_delete: :nullify }
      t.timestamps
      t.index %i[venue_id starts_at]
    end

    create_table :outside_show_people do |t|
      t.references :outside_show, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :person, null: false, foreign_key: { on_delete: :cascade }
      t.boolean :hidden, null: false, default: false
      t.timestamps
      t.index %i[outside_show_id person_id], unique: true
    end
  end
end
