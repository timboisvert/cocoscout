# frozen_string_literal: true

# Website forms (Tim, 2026-12-07): a form on an organization's own website
# (the Stars & Garters booking form) posts straight to CocoScout instead of
# FormSubmit. Nothing about its fields is set up ahead of time: whatever the
# form sends is kept, in the order it came, and emailed on to the people the
# organization chose.
class CreateWebsiteForms < ActiveRecord::Migration[8.1]
  def change
    create_table :website_forms do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :created_by_user, foreign_key: { to_table: :users }
      t.string :name, null: false
      t.string :token, null: false
      # Who each submission is emailed to, as addresses.
      t.jsonb :recipients, null: false, default: []
      # The website it lives on (a host like starsandgarterstheater.com). When
      # set, a post that says it came from anywhere else is turned away.
      t.string :website
      t.datetime :last_submitted_at
      t.timestamps
    end
    add_index :website_forms, :token, unique: true

    create_table :website_form_submissions do |t|
      t.references :website_form, null: false, foreign_key: true
      t.references :organization, null: false, foreign_key: true
      # [[name, value], ...] in the order the form sent them.
      t.jsonb :fields, null: false, default: []
      t.string :email
      t.string :subject
      t.string :page_url
      t.string :ip_address
      t.string :user_agent
      t.datetime :handled_at
      t.timestamps
    end
    add_index :website_form_submissions, %i[website_form_id created_at]
  end
end
