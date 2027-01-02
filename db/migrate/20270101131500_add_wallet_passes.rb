# frozen_string_literal: true

# 1.7, Wallet (the plan's §5): a ticket in Apple Wallet and Google Wallet.
#
# - A pass per ticket, made the first time the ticket is added to a wallet:
#   the serial Apple knows it by, the token a phone proves itself with, when
#   it last changed (what a phone is sent when it asks what's new), and when
#   Google was given the ticket.
# - An iPhone that holds a pass and wants to hear when it changes.
class AddWalletPasses < ActiveRecord::Migration[8.1]
  def change
    create_table :wallet_passes do |t|
      t.references :ticket, null: false, foreign_key: true, index: { unique: true }
      t.string :serial, null: false
      t.string :auth_token, null: false
      t.datetime :changed_at, null: false
      t.datetime :google_saved_at
      t.timestamps
      t.index :serial, unique: true
    end

    create_table :wallet_pass_registrations do |t|
      t.references :wallet_pass, null: false, foreign_key: true
      t.string :device_library_identifier, null: false
      t.string :push_token, null: false
      t.timestamps
      t.index %i[device_library_identifier wallet_pass_id], unique: true, name: "index_wallet_pass_registrations_on_device_and_pass"
    end
  end
end
