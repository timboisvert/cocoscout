# frozen_string_literal: true

# The newsletter tool (newsletters plan, steps 4 to 8; Tim, 2026-12-07: "do
# four through eight"), all its columns and tables in one place:
#
#   the composer   an email is a list of blocks, and an organization's emails
#                  have a look (banner or logo, font, button shape)
#   who and when   an email can wait for a set time, and can be a second
#                  send of an earlier one
#   tracking       opens and clicks per copy, and clicks by link
#   growing        a welcome email per organization, and suggestions put away
#   CocoScout's    The Scouting Report is an email with no organization,
#   own            whose copies go to users, not followers
class NewsletterToolTables < ActiveRecord::Migration[8.1]
  def change
    change_table :follower_emails, bulk: true do |t|
      t.jsonb :blocks, default: [], null: false
      t.string :kind, default: "newsletter", null: false
      t.datetime :scheduled_at
      t.bigint :scheduled_by_id
      t.bigint :resend_of_id
      t.string :suggestion_key
      t.index :kind
      t.index :scheduled_at, where: "scheduled_at IS NOT NULL"
    end
    change_column_null :follower_emails, :organization_id, true

    change_table :follower_email_deliveries, bulk: true do |t|
      t.datetime :opened_at
      t.integer :opens_count, default: 0, null: false
      t.datetime :clicked_at
      t.integer :clicks_count, default: 0, null: false
      t.bigint :user_id
      t.index %i[follower_email_id user_id], unique: true, where: "user_id IS NOT NULL", name: "index_follower_email_deliveries_one_per_user"
    end
    change_column_null :follower_email_deliveries, :follower_id, true

    create_table :follower_email_links do |t|
      t.references :follower_email, null: false, foreign_key: true
      t.text :url, null: false
      t.integer :position, null: false
      t.integer :clicks_count, default: 0, null: false
      t.timestamps
      t.index %i[follower_email_id position], unique: true
    end

    create_table :follower_email_clicks do |t|
      t.references :follower_email_delivery, null: false, foreign_key: true
      t.references :follower_email_link, null: false, foreign_key: true
      t.datetime :created_at, null: false
    end

    change_table :organizations, bulk: true do |t|
      t.string :email_header_style
      t.string :email_font
      t.string :email_button_shape
      t.boolean :welcome_email_on, default: false, null: false
      t.jsonb :newsletter_suggestions_dismissed, default: [], null: false
    end

    add_column :followers, :welcome_sent_at, :datetime
    add_column :users, :scouting_report_stopped_at, :datetime
  end
end
