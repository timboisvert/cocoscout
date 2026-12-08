# frozen_string_literal: true

# A date's wheelchair spaces and companion seats are kept for people who
# need them until the rest of their zone sells out. The box office can let
# them go to everyone on one date before then (the date's seat map, "Kept
# for access", Let go).
class AccessSeatsCanBeLetGo < ActiveRecord::Migration[8.1]
  def change
    add_column :ticket_listings, :access_seats_let_go_at, :datetime
  end
end
