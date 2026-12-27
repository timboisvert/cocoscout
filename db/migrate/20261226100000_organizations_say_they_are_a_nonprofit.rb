# frozen_string_literal: true

# 1.6, Nonprofits (Tim, 2026-12-26): being a nonprofit is a fact about the
# organization, so it is stated once, on the organization, and read
# everywhere (NonprofitStatus). The facts that go with the answer are kept
# beside it: the kind of nonprofit, the month its year starts, who signs
# letters to donors, and its state's sales tax exemption certificate. The
# legal name and EIN stay where they are, in organization_tax_settings.
#
# It replaces organizations.books_nonprofit (a checkbox under Books) and
# ticketing_profiles.donation_tax_receipts (a switch under Donations).
# Whoever ticked either one is a nonprofit here. Both old columns stay,
# unread, until a later release drops them: migrations run while the
# release before this one is still serving.
class OrganizationsSayTheyAreANonprofit < ActiveRecord::Migration[8.1]
  def up
    add_column :organizations, :nonprofit, :boolean, null: false, default: false

    create_table :nonprofit_profiles do |t|
      t.references :organization, null: false, foreign_key: true, index: { unique: true }
      t.string :kind
      t.integer :year_start_month, null: false, default: 1
      t.string :signer_name
      t.string :signer_title
      t.string :exemption_state
      t.string :exemption_number
      t.date :exemption_expires_on
      # CocoScout found the EIN on the IRS's list of exempt organizations.
      t.datetime :irs_confirmed_at
      t.bigint :irs_confirmed_by_id
      t.datetime :answered_at
      t.bigint :answered_by_id
      t.timestamps
    end

    execute <<~SQL.squish
      UPDATE organizations SET nonprofit = TRUE
      WHERE books_nonprofit = TRUE
         OR id IN (SELECT organization_id FROM ticketing_profiles WHERE donation_tax_receipts = TRUE)
    SQL
    # "We are a 501(c)(3) organization" was the old switch's own words.
    execute <<~SQL.squish
      INSERT INTO nonprofit_profiles (organization_id, kind, year_start_month, created_at, updated_at)
      SELECT organization_id, 'c3', 1, NOW(), NOW() FROM ticketing_profiles WHERE donation_tax_receipts = TRUE
    SQL
  end

  def down
    drop_table :nonprofit_profiles
    remove_column :organizations, :nonprofit
  end
end
