# frozen_string_literal: true

# What's new (Tim, 2026-12-15): items written in superadmin, and what each
# person has done with them.
class CreateWhatsNew < ActiveRecord::Migration[8.1]
  def change
    create_table :whats_new_items do |t|
      t.string :title, null: false, default: ""
      t.string :audience, null: false, default: "performers"
      # What the main button opens: "launch_page", "place", or "nothing".
      t.string :opens, null: false, default: "nothing"
      t.string :launch_page
      t.string :place
      t.string :web_address
      t.string :button_text
      t.string :second_button_text
      t.string :second_place
      t.string :second_web_address
      t.string :icon, null: false, default: "megaphone"
      # The card on Home, and for how many days.
      t.boolean :on_home, null: false, default: true
      t.integer :home_days, null: false, default: 7
      t.boolean :notify, null: false, default: false
      t.datetime :notified_at
      # Empty is a draft; a time ahead is scheduled; a time gone by is showing.
      t.datetime :shows_at
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
    end
    add_index :whats_new_items, %i[audience shows_at]

    create_table :whats_new_views do |t|
      t.references :whats_new_item, null: false, foreign_key: true, index: false
      t.references :user, null: false, foreign_key: true
      t.datetime :seen_at
      t.datetime :read_at
      t.datetime :opened_at
      t.datetime :dismissed_at
      t.timestamps
    end
    add_index :whats_new_views, %i[whats_new_item_id user_id], unique: true
  end
end
