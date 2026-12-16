# frozen_string_literal: true

# Shared venues (Tim, 2026-12-16). A real place is one record, the `venues`
# the open mic pages already use, and an organization's location is its use
# of one. A location keeps its organization's own things (rooms, notes,
# seat charts, access answers); its name and address are the venue's, kept
# on it as a copy so everything that reads a location reads on as before.
class ShareVenues < ActiveRecord::Migration[8.1]
  def change
    # also_called: the other names searching finds it by. private_home: never
    # offered to anyone but the organization that added it. joined_into: this
    # one turned out to be that one (VenueMerge); kept so a join can be undone.
    change_table :venues, bulk: true do |t|
      t.string :also_called, array: true, default: [], null: false
      t.string :street_key
      t.boolean :private_home, default: false, null: false
      t.references :added_by_organization, foreign_key: { to_table: :organizations, on_delete: :nullify }
      t.references :joined_into, foreign_key: { to_table: :venues }
      t.index :street_key
    end

    create_table :venue_rooms do |t|
      t.references :venue, null: false, foreign_key: true
      t.string :name, null: false, limit: 80
      t.references :joined_into, foreign_key: { to_table: :venue_rooms }
      t.timestamps
    end

    change_table :locations, bulk: true do |t|
      t.references :venue, foreign_key: true
      t.references :joined_into, foreign_key: { to_table: :locations }
    end
    add_reference :location_spaces, :venue_room, foreign_key: { on_delete: :nullify }

    # Two venues, or two rooms of one venue, that might be the same. answer:
    # nil until a person decides, then "same" or "different".
    create_table :venue_lookalikes do |t|
      t.string :kind, null: false, default: "venue"
      t.bigint :first_id, null: false
      t.bigint :second_id, null: false
      t.string :reason, null: false
      t.string :answer
      t.references :answered_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :answered_at
      t.timestamps
      t.index %i[kind first_id second_id], unique: true
      t.index :answer
    end

    # One join, with everything it moved, which is what Undo puts back.
    create_table :venue_joins do |t|
      t.string :kind, null: false, default: "venue"
      t.bigint :kept_id, null: false
      t.bigint :gone_id, null: false
      t.jsonb :moved, null: false, default: {}
      t.boolean :automatic, null: false, default: false
      t.references :joined_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :undone_at
      t.references :undone_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index %i[kind kept_id]
    end

    create_table :venue_corrections do |t|
      t.references :venue, null: false, foreign_key: true
      t.references :organization, foreign_key: { on_delete: :nullify }
      t.references :user, foreign_key: { on_delete: :nullify }
      t.text :note, null: false
      t.datetime :answered_at
      t.references :answered_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end

    # "To be announced" is an answer to where a show is, not a place.
    add_column :shows, :place_to_be_announced, :boolean, default: false, null: false
  end
end
