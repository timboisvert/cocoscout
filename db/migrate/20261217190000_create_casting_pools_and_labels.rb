# frozen_string_literal: true

# Talent pools stop belonging to one production (1.5.2, Tim, 2026-12-16): a
# pool is the organization's, for any production or for the ones chosen, or it
# is one production's own. Who is in it is chosen by hand, or everyone who
# matches two lists the organization keeps about its performers: what they do,
# and what they're good for.
class CreateCastingPoolsAndLabels < ActiveRecord::Migration[8.1]
  def change
    change_table :talent_pools do |t|
      t.references :organization, foreign_key: true
      # Everyone who matches, in place of people chosen by hand.
      t.boolean :fills_itself, null: false, default: false
      # Any production can use it, in place of only the ones chosen.
      t.boolean :any_production, null: false, default: false
      # A new production casts from it from the start.
      t.boolean :starts_new_productions, null: false, default: false
      # Kept, and used by nothing: a list nobody casts from any more.
      t.datetime :set_aside_at
    end
    change_column_null :talent_pools, :production_id, true

    # The productions that may use a pool that isn't for any production. Which
    # ones do use it is talent_pool_shares.
    create_table :talent_pool_productions do |t|
      t.references :talent_pool, null: false, foreign_key: true
      t.references :production, null: false, foreign_key: true
      t.timestamps
      t.index %i[talent_pool_id production_id], unique: true
    end

    create_table :casting_labels do |t|
      t.references :organization, null: false, foreign_key: true
      t.string :kind, null: false
      t.string :name, null: false, limit: 60
      t.timestamps
      t.index "organization_id, kind, lower((name)::text)", unique: true, name: "index_casting_labels_on_organization_kind_and_name"
    end

    create_table :person_casting_labels do |t|
      t.references :casting_label, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.timestamps
      t.index %i[casting_label_id person_id], unique: true
    end

    create_table :talent_pool_labels do |t|
      t.references :talent_pool, null: false, foreign_key: true
      t.references :casting_label, null: false, foreign_key: true
      t.timestamps
      t.index %i[talent_pool_id casting_label_id], unique: true
    end

    # Matches the pool, and a manager took them out of it.
    create_table :talent_pool_left_outs do |t|
      t.references :talent_pool, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.timestamps
      t.index %i[talent_pool_id person_id], unique: true
    end

    # Still in their pools, and never cast from in this production.
    create_table :production_left_outs do |t|
      t.references :production, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.boolean :left_themselves, null: false, default: false
      t.timestamps
      t.index %i[production_id person_id], unique: true
    end

    # "Only people who are good for ...", on the pools a production uses.
    create_table :production_good_fors do |t|
      t.references :production, null: false, foreign_key: true
      t.references :casting_label, null: false, foreign_key: true
      t.timestamps
      t.index %i[production_id casting_label_id], unique: true
    end
  end
end
