# frozen_string_literal: true

# What a phone did while working the door with no connection
# (TicketDoorAction, TicketDoorActions): one row per action the phone sent
# once its connection came back. The phone gives each action its own id
# (client_id), so an action is applied once however many times it is sent.
# acted_at is the phone's clock; received_at is ours. An action that did not
# add up (a ticket checked in twice, a refunded ticket let in, a code that is
# no ticket, comps past the limit or the seats) is kept with needs_look and a
# note, for the date's list in Ticketing, and is never refused.
class CreateTicketDoorActions < ActiveRecord::Migration[8.1]
  def change
    create_table :ticket_door_actions do |t|
      t.references :organization, null: false, foreign_key: { on_delete: :cascade }
      t.references :ticket_listing, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :user, foreign_key: { on_delete: :nullify }
      t.string :client_id, null: false
      t.string :device_id
      t.string :device_name
      t.string :kind, null: false
      t.references :ticket, foreign_key: { on_delete: :nullify }
      t.references :ticket_order, foreign_key: { on_delete: :nullify }
      t.references :ticket_order_item, foreign_key: { on_delete: :nullify }
      t.string :code
      t.jsonb :details, null: false, default: {}
      t.datetime :acted_at, null: false
      t.datetime :received_at, null: false
      t.string :outcome, null: false
      t.boolean :needs_look, null: false, default: false
      t.text :note
      t.datetime :looked_at
      t.references :looked_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index %i[ticket_listing_id client_id], unique: true, name: "index_ticket_door_actions_once_per_phone_id"
      t.index %i[ticket_listing_id acted_at], name: "index_ticket_door_actions_on_listing_and_time"
    end
  end
end
