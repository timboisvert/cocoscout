# frozen_string_literal: true

# A date a performer keeps off their public profile (Tim, 2026-12-15).
class CreateProfileHiddenDates < ActiveRecord::Migration[8.1]
  def change
    create_table :profile_hidden_dates do |t|
      t.references :person, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :show, null: false, foreign_key: { on_delete: :cascade }
      t.timestamps
      t.index [ :person_id, :show_id ], unique: true
    end
  end
end
