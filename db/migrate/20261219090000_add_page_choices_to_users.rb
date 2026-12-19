# frozen_string_literal: true

# What a person last chose on a page, kept with their account so it is the
# same on every device: first, the Sales chart's view on Manage Ticketing
# (Tim, 2026-12-19: "I'd like it to remember the one that I selected").
class AddPageChoicesToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :page_choices, :jsonb, default: {}, null: false
  end
end
