# frozen_string_literal: true

# 1.7, Google (the plan's §1, steps 3 to 5): what search engines are told
# about a date beyond its name, time, and prices.
#
# - A date remembers the time it was first announced for, so a moved date
#   says Rescheduled with its previous start.
# - Who's performing, on a production's ticket page or one date's.
# - A venue's phone, website, and its place on Google Maps.
class GoogleListingDetails < ActiveRecord::Migration[8.1]
  def up
    add_column :ticket_listings, :first_starts_at, :datetime
    add_column :ticket_listings, :performers, :string, array: true, null: false, default: []
    add_column :production_ticketings, :performers, :string, array: true, null: false, default: []
    add_column :venues, :phone, :string
    add_column :venues, :website, :string
    add_column :venues, :google_place_id, :string

    # Every date the public has seen is taken to have been announced for
    # the time it has today: what it was moved from before this isn't known.
    execute <<~SQL.squish
      UPDATE ticket_listings SET first_starts_at = shows.date_and_time
      FROM shows WHERE shows.id = ticket_listings.show_id AND ticket_listings.first_public_at IS NOT NULL
    SQL
  end

  def down
    remove_column :ticket_listings, :first_starts_at
    remove_column :ticket_listings, :performers
    remove_column :production_ticketings, :performers
    remove_column :venues, :phone
    remove_column :venues, :website
    remove_column :venues, :google_place_id
  end
end
