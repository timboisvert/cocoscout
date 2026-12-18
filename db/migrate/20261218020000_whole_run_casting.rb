# The same cast for the whole run: a production can be cast once, for every
# date, with covers who step in on one date. Each date still holds its own
# cast (show_person_role_assignments); these rows are what every coming
# date is brought into line with.
class WholeRunCasting < ActiveRecord::Migration[8.1]
  def change
    add_column :productions, :cast_for, :string, default: "date", null: false

    create_table :run_casts do |t|
      t.references :production, null: false, foreign_key: true
      t.references :role, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.boolean :cover, default: false, null: false
      t.timestamps
    end
    add_index :run_casts, %i[role_id person_id], unique: true
  end
end
