# frozen_string_literal: true

# Places held for wheelchair users and their companions on a date sold by
# count (accessibility plan §3): how many a production holds on each date,
# the same two numbers on each date so the seat counter reads them without
# another lookup, and which place a ticket is.
class AddAccessPlacesByCount < ActiveRecord::Migration[8.0]
  def change
    add_column :production_ticketings, :access_wheelchair_places, :integer
    add_column :production_ticketings, :access_companion_places, :integer
    add_column :ticket_listings, :access_wheelchair_places, :integer
    add_column :ticket_listings, :access_companion_places, :integer
    add_column :tickets, :access_place, :string
  end
end
