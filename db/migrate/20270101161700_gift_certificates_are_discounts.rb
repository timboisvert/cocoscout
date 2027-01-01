# frozen_string_literal: true

# 1.7, gift certificates the organization issues (the Ticketing Growth plan,
# section 4). A certificate is a discount, not money owed: promotional is
# true for every new one. One that was sold for money before this, or that
# already paid for an order as money, keeps promotional false and stays
# money owed (Gift certificates outstanding), as it was.
#
# Also: a value in tickets, an expiry date, where it came from (issued by
# hand, a batch, an apology, a membership, a donation), batches, the part of
# a ticket's discount that a certificate took off, and donors' thank-yous.
#
# Plain SQL only: no app code runs here.
class GiftCertificatesAreDiscounts < ActiveRecord::Migration[8.1]
  def up
    create_table :ticket_gift_certificate_batches do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :issued_by, foreign_key: { to_table: :users }
      t.references :ticket_listing, foreign_key: true
      t.string :name, null: false
      t.string :origin, null: false, default: "batch"
      t.string :delivery, null: false, default: "sheet"
      t.integer :quantity, null: false, default: 0
      t.integer :amount_cents, null: false, default: 0
      t.integer :tickets_count
      t.date :expires_on
      t.timestamps
    end

    change_table :ticket_gift_certificates, bulk: true do |t|
      t.boolean :promotional, null: false, default: true
      t.integer :tickets_count
      t.integer :remaining_tickets
      t.date :expires_on
      t.string :origin, null: false, default: "issued"
      t.references :ticket_gift_certificate_batch, foreign_key: true, index: { name: "index_gift_certificates_on_batch_id" }
      t.string :source_type
      t.bigint :source_id
      t.integer :stated_value_cents
    end
    add_index :ticket_gift_certificates, %i[source_type source_id], name: "index_gift_certificates_on_source"
    add_index :ticket_gift_certificates, %i[organization_id recipient_email], name: "index_gift_certificates_on_org_and_recipient"

    # Sold for money, or already spent as money: it stays money owed.
    execute <<~SQL.squish
      UPDATE ticket_gift_certificates SET promotional = FALSE
      WHERE paid_cents > 0
         OR id IN (SELECT ticket_gift_certificate_id FROM ticket_gift_certificate_redemptions WHERE status IN ('held', 'redeemed', 'refunded'))
    SQL

    add_column :ticket_gift_certificate_redemptions, :tickets_count, :integer, null: false, default: 0
    add_column :tickets, :certificate_discount_cents, :integer, null: false, default: 0
    add_column :ticket_orders, :certificate_discount_cents, :integer, null: false, default: 0
    add_column :ticket_refunds, :certificate_returned_cents, :integer, null: false, default: 0
    add_column :ticket_refunds, :certificate_returned_tickets, :integer, null: false, default: 0

    add_column :ticketing_profiles, :gift_certificate_expiry, :string, null: false, default: "one_year"
    add_column :ticketing_profiles, :donation_thanks_enabled, :boolean, null: false, default: false

    create_table :donation_thank_yous do |t|
      t.references :organization, null: false, foreign_key: true
      t.integer :floor_cents, null: false
      t.integer :amount_cents, null: false, default: 0
      t.integer :tickets_count
      t.timestamps
    end
    add_index :donation_thank_yous, %i[organization_id floor_cents], unique: true

    add_column :ticket_donations, :thank_you_declined, :boolean, null: false, default: false
    add_column :ticket_donations, :thank_you_value_cents, :integer, null: false, default: 0
    add_column :ticket_donations, :thank_you_words, :string
  end

  def down
    remove_column :ticket_donations, :thank_you_words
    remove_column :ticket_donations, :thank_you_value_cents
    remove_column :ticket_donations, :thank_you_declined
    drop_table :donation_thank_yous
    remove_column :ticketing_profiles, :donation_thanks_enabled
    remove_column :ticketing_profiles, :gift_certificate_expiry
    remove_column :ticket_refunds, :certificate_returned_tickets
    remove_column :ticket_refunds, :certificate_returned_cents
    remove_column :ticket_orders, :certificate_discount_cents
    remove_column :tickets, :certificate_discount_cents
    remove_column :ticket_gift_certificate_redemptions, :tickets_count
    remove_index :ticket_gift_certificates, name: "index_gift_certificates_on_org_and_recipient"
    remove_index :ticket_gift_certificates, name: "index_gift_certificates_on_source"
    change_table :ticket_gift_certificates, bulk: true do |t|
      t.remove :stated_value_cents, :source_id, :source_type, :origin, :expires_on, :remaining_tickets, :tickets_count, :promotional
      t.remove_references :ticket_gift_certificate_batch, foreign_key: true, index: { name: "index_gift_certificates_on_batch_id" }
    end
    drop_table :ticket_gift_certificate_batches
  end
end
