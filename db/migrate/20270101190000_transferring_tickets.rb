# frozen_string_literal: true

# Transferring tickets, and tickets sent as a gift (1.7 plan §6).
#
# A transfer (TicketTransfer) is one ticket going from its buyer to someone
# else: the ticket gets a new code and a holder's email, and the code it had
# stays here so the scanner can say where the ticket went. A gift at
# checkout is the same record, made when the order is paid; what the buyer
# entered waits on the order until then.
#
# The setting cascades: the box office's answer, a production's own (nil:
# the box office's), and a date's own (nil: the one above it).
class TransferringTickets < ActiveRecord::Migration[8.1]
  def change
    create_table :ticket_transfers do |t|
      t.references :organization, null: false, foreign_key: true
      t.references :ticket, null: false, foreign_key: true
      t.references :ticket_order, null: false, foreign_key: true
      t.references :patron, foreign_key: true
      t.references :transferred_by, foreign_key: { to_table: :users }
      t.references :taken_back_by, foreign_key: { to_table: :users }
      # One page for everything one person received in one go (a gift of
      # four tickets is four transfers with one token).
      t.string :token, null: false
      t.string :kind, null: false, default: "transfer"
      t.string :from_name
      t.string :from_email
      t.string :to_name, null: false
      t.string :to_email, null: false
      t.text :note
      t.string :old_code, null: false
      t.string :new_code, null: false
      t.boolean :hide_price, null: false, default: false
      # A gift's day to arrive; nil: at once.
      t.datetime :send_at
      t.datetime :sent_at
      t.datetime :reminded_at
      t.datetime :taken_back_at
      # What the holder was last notified of, so a date that moves or a
      # ticket that stops working is noticed once (TicketTransferNotices).
      t.datetime :notified_starts_at
      t.boolean :notified_canceled, null: false, default: false
      t.datetime :stopped_notice_at
      t.timestamps
    end
    add_index :ticket_transfers, :token
    add_index :ticket_transfers, :old_code
    add_index :ticket_transfers, :new_code
    add_index :ticket_transfers, %i[organization_id to_email]

    add_column :tickets, :holder_email, :string
    add_reference :tickets, :ticket_transfer, foreign_key: { on_delete: :nullify }, index: { where: "ticket_transfer_id IS NOT NULL" }

    # What the buyer entered under "Send these tickets as a gift".
    add_column :ticket_orders, :gift_name, :string
    add_column :ticket_orders, :gift_email, :string
    add_column :ticket_orders, :gift_message, :text
    add_column :ticket_orders, :gift_send_at, :datetime
    add_column :ticket_orders, :gift_hide_price, :boolean, null: false, default: false

    add_column :ticketing_profiles, :transfers_enabled, :boolean, null: false, default: true
    add_column :ticketing_profiles, :transfer_cutoff_hours, :integer, null: false, default: 2
    add_column :ticketing_profiles, :comp_transfers_enabled, :boolean, null: false, default: false
    %i[production_ticketings ticket_listings].each do |table|
      add_column table, :transfers_enabled, :boolean
      add_column table, :transfer_cutoff_hours, :integer
      add_column table, :comp_transfers_enabled, :boolean
    end

    # A pass in the buyer's wallet is retired when its ticket is transferred:
    # it says so, keeps the code it had, and never learns the new one. The
    # new holder's pass is a new row.
    add_column :wallet_passes, :retired_at, :datetime
    add_column :wallet_passes, :retired_code, :string
    add_column :wallet_passes, :retired_words, :string
    remove_index :wallet_passes, :ticket_id, unique: true
    add_index :wallet_passes, :ticket_id, unique: true, where: "retired_at IS NULL", name: "index_wallet_passes_on_live_ticket"
    add_index :wallet_passes, :ticket_id, name: "index_wallet_passes_on_ticket_id"
  end
end
