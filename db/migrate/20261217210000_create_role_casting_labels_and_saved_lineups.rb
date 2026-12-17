# frozen_string_literal: true

# Who can fill a role or act, when it's "people who do one of these", and the
# lineups an organization keeps to use again.
class CreateRoleCastingLabelsAndSavedLineups < ActiveRecord::Migration[8.1]
  def change
    create_table :role_casting_labels do |t|
      # A production's roles are deleted in one statement, so these go with them.
      t.references :role, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :casting_label, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
      t.index %i[role_id casting_label_id], unique: true
    end

    create_table :saved_lineups do |t|
      t.references :organization, null: false, foreign_key: true, index: false
      t.string :name, null: false
      t.boolean :act_based, null: false, default: false
      t.jsonb :items, null: false, default: []
      t.timestamps
      t.index "organization_id, act_based, lower(name)", unique: true, name: "index_saved_lineups_on_organization_and_name"
    end
  end
end
