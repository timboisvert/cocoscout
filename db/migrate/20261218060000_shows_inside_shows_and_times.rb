# A spot in a date's order can hold another show (a contracted show inside a
# bigger one), a spot can say when it goes on, and a cast person can have
# their own call time for a date.
class ShowsInsideShowsAndTimes < ActiveRecord::Migration[8.1]
  def change
    add_reference :roles, :guest_show, foreign_key: { to_table: :shows, on_delete: :nullify }
    add_column :roles, :starts_minute, :integer
    add_column :roles, :ends_minute, :integer
    add_column :roles, :guest_notified_at, :datetime

    create_table :cast_call_times do |t|
      t.references :show, null: false, foreign_key: true
      t.references :person, null: false, foreign_key: true
      t.integer :minute, null: false
      t.timestamps
      t.index %i[show_id person_id], unique: true
    end
  end
end
