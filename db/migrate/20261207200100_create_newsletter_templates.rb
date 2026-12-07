# frozen_string_literal: true

# Templates (the Newsletters redesign, page 22): a layout of blocks an
# organization starts an email from. Its own are rows here; the starters
# that come with CocoScout are in code (NewsletterStarters).
class CreateNewsletterTemplates < ActiveRecord::Migration[8.1]
  def change
    create_table :newsletter_templates do |t|
      t.references :organization, null: false, foreign_key: true
      t.string :name, null: false
      t.string :subject
      t.string :preheader
      t.jsonb :blocks, default: [], null: false
      # What a starter needs besides its blocks (a date to be about, who it
      # goes to), carried along when one is made the organization's own.
      t.jsonb :settings, default: {}, null: false
      t.string :starter_key
      t.bigint :saved_from_email_id
      t.bigint :created_by_id
      t.integer :uses_count, default: 0, null: false
      t.datetime :last_used_at
      t.timestamps
    end
    add_index :newsletter_templates, :saved_from_email_id
    add_index :newsletter_templates, :created_by_id
  end
end
