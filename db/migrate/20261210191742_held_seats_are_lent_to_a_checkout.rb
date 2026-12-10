# frozen_string_literal: true

# A checkout that takes seats out of a hold (a subscriber's renewal seats, the
# members' block) borrows them for as long as its own hold lasts, in place of
# deleting them from the hold: a checkout nobody pays for gives them back by
# itself when lent_until passes (Ticketing::Seating#holds_by_seat).
class HeldSeatsAreLentToACheckout < ActiveRecord::Migration[8.1]
  def change
    add_column :ticket_seat_hold_seats, :lent_until, :datetime
  end
end
