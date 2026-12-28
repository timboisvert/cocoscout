# frozen_string_literal: true

# 1.6, Nonprofits: money given for a purpose (funds), a campaign with a
# goal and a page of its own, donations that came by check, cash, bank
# transfer, grant, or as goods and services, and the letter each donor
# gets when the year is over.
class FundsCampaignsAndRecordedDonations < ActiveRecord::Migration[8.1]
  def change
    # journal_lines.fund_id has been there since 1.3 with nothing to name.
    create_table :funds do |t|
      t.references :organization, null: false, foreign_key: true
      t.string :name, null: false
      t.string :description
      t.string :kind, null: false, default: "donor"
      t.date :spend_by
      t.datetime :archived_at
      t.timestamps
    end
    add_index :funds, "organization_id, lower(name)", unique: true, name: "index_funds_on_organization_and_name"

    create_table :donation_campaigns do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :fund, foreign_key: true
      t.string :short_code
      t.string :name, null: false
      t.string :purpose
      t.text :story
      t.bigint :goal_cents
      t.date :starts_on
      t.date :ends_on
      t.string :progress, null: false, default: "raised_and_goal"
      t.boolean :closes_at_goal, null: false, default: false
      t.boolean :at_checkout, null: false, default: true
      t.boolean :at_door, null: false, default: true
      t.boolean :on_page, null: false, default: true
      t.datetime :ended_at
      t.timestamps
    end
    add_index :donation_campaigns, :short_code, unique: true

    add_reference :ticket_donations, :donation_campaign, index: true
    add_reference :ticket_donations, :fund, index: true
    add_column :ticket_donations, :check_number, :string
    add_column :ticket_donations, :description, :string

    add_reference :money_records, :fund, index: true

    create_table :donation_letters do |t|
      t.references :organization, null: false, foreign_key: true
      t.integer :year, null: false
      # The donor's email address, or "name:greta lindqvist" for one with none.
      t.string :donor_key, null: false
      t.string :donor_email
      t.string :donor_name
      t.bigint :total_cents, null: false, default: 0
      t.integer :donations_count, null: false, default: 0
      t.string :token, null: false
      t.datetime :sent_at
      t.bigint :sent_by_id
      t.timestamps
    end
    add_index :donation_letters, %i[organization_id year donor_key], unique: true
    add_index :donation_letters, :token, unique: true
  end
end
