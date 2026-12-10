# frozen_string_literal: true

# Sync my calendar (Tim, 2026-12-10): one person's CocoScout dates on their
# own calendar. A personal calendar is one user's: their private link for
# Apple Calendar, Outlook, and others, their Google connection when they
# have one, and the switches for what goes on it. Each event CocoScout
# keeps on their Google calendar has a row, as the organization's calendar
# has (calendar_sync_events).
class CreatePersonalCalendars < ActiveRecord::Migration[8.1]
  def change
    create_table :personal_calendars do |t|
      t.references :user, null: false, foreign_key: true, index: { unique: true }
      t.string :feed_token, null: false
      t.string :google_status, null: false, default: "disconnected"
      t.text :credentials
      t.jsonb :settings, null: false, default: {}
      t.datetime :connected_at
      t.datetime :last_synced_at
      t.text :last_error
      t.datetime :sync_requested_at
      t.datetime :feed_read_at
      t.timestamps
    end
    add_index :personal_calendars, :feed_token, unique: true

    create_table :personal_calendar_events do |t|
      t.references :personal_calendar, null: false, foreign_key: true, index: false
      t.string :key, null: false
      t.string :external_id, null: false
      t.string :digest, null: false
      t.datetime :starts_at, null: false
      t.datetime :synced_at, null: false
      t.timestamps
    end
    add_index :personal_calendar_events, %i[personal_calendar_id key], unique: true, name: "index_personal_calendar_events_on_what"
  end
end
