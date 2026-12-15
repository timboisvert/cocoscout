# frozen_string_literal: true

# The Contact button on a performer's public profile opens a short form (Tim,
# 2026-12-15): what a visitor wrote, on its way to the performer.
class PublicProfilesHaveAContactForm < ActiveRecord::Migration[8.1]
  def change
    create_table :profile_inquiries do |t|
      t.references :person, null: false, foreign_key: true, index: false
      t.string :name, null: false
      t.string :email, null: false
      t.text :body, null: false
      t.timestamps
    end
    add_index :profile_inquiries, %i[person_id created_at]
    add_index :profile_inquiries, %i[email created_at]
  end
end
