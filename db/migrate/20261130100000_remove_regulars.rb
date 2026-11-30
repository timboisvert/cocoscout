# Regulars (standing scheduling rules in Staffing) is removed: the rules
# table and the organization's switch go with it (Tim, 2026-11-30).
class RemoveRegulars < ActiveRecord::Migration[8.1]
  def change
    drop_table :scheduling_rules do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.references :house_role, null: false, foreign_key: true
      t.integer :rule_type, default: 0, null: false
      t.references :production, foreign_key: true
      t.integer :day_of_week
      t.time :starts_local_time
      t.time :ends_local_time
      t.datetime :archived_at
      t.timestamps
      t.index %i[organization_id archived_at]
    end

    remove_column :organizations, :staffing_regulars_enabled, :boolean, default: false, null: false
  end
end
