# frozen_string_literal: true

# Donations (1.5, step 11; Tim, 2026-12-08: "Yes, build it"). A donation is
# one more line on a checkout's payment (TicketPurchase), like a membership
# or a pass, or cash recorded at the door. Its settings sit where fees,
# comps, and refunds do: on the box office, with a production and a date
# able to use their own (nil uses the one above).
class CreateTicketDonations < ActiveRecord::Migration[8.1]
  def change
    change_table :ticketing_profiles, bulk: true do |t|
      t.boolean :donations_enabled, default: false, null: false
      t.string :donation_heading
      t.text :donation_message
      t.integer :donation_amounts, array: true, default: [ 1000, 2000, 5000 ], null: false
      t.boolean :donation_cover_fees, default: true, null: false
      # What someone who covers the fees is charged: the next whole dollar,
      # or the fees to the cent.
      t.string :donation_cover_rounding, default: "dollar", null: false
      t.boolean :donations_at_checkout, default: true, null: false
      t.boolean :donations_at_door, default: true, null: false
      t.boolean :donation_page, default: true, null: false
      # "We are a 501(c)(3)": the thank-you carries the tax sentence.
      t.boolean :donation_tax_receipts, default: false, null: false
    end

    %i[production_ticketings ticket_listings].each do |table|
      change_table table, bulk: true do |t|
        # nil uses the one above; "request" or "none" is this one's own.
        t.string :donation_mode
        t.string :donation_heading
        t.text :donation_message
        t.integer :donation_amounts, array: true
        t.boolean :donation_cover_fees
        t.string :donation_cover_rounding
      end
    end

    # "No donation today", chosen on a checkout that requests one.
    add_column :ticket_purchases, :donation_declined, :boolean, default: false, null: false

    create_table :ticket_donations do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :ticket_purchase, foreign_key: { on_delete: :nullify }
      # The order it was given with, and the date and production it is for.
      t.references :ticket_order, foreign_key: { on_delete: :nullify }
      t.references :ticket_listing, foreign_key: { on_delete: :nullify }
      t.references :production, foreign_key: { on_delete: :nullify }
      t.references :recorded_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.string :token, null: false
      t.string :status, default: "pending", null: false
      t.string :channel, default: "checkout", null: false
      t.string :donor_name
      t.string :donor_email
      # The gift they chose, and whether they chose to cover the fees.
      t.integer :amount_cents, null: false
      t.boolean :fees_covered, default: false, null: false
      # At checkout: an amount is chosen and "cover the fees?" is not answered yet.
      t.boolean :fees_asked, default: false, null: false
      t.string :cover_rounding, default: "dollar", null: false
      # What they pay: the whole of it is the gift.
      t.integer :total_cents, default: 0, null: false
      t.integer :platform_fee_cents, default: 0, null: false
      t.integer :processing_cents, default: 0, null: false
      t.integer :org_net_cents, default: 0, null: false
      t.integer :stripe_fee_cents
      t.boolean :tax_receipt, default: false, null: false
      t.datetime :paid_at
      t.datetime :receipt_sent_at
      t.datetime :refunded_at
      t.integer :refunded_cents, default: 0, null: false
      t.integer :refund_org_debit_cents, default: 0, null: false
      t.string :stripe_refund_id
      t.timestamps
      t.index :token, unique: true
      t.index %i[organization_id status paid_at]
      t.index %i[organization_id donor_email]
    end

    reversible do |dir|
      dir.up { TicketingTemplates.ensure!(keys: %w[ticket_donation_thank_you ticket_donation_with_tickets]) }
    end
  end
end
