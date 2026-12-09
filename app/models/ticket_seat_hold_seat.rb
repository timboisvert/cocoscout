# frozen_string_literal: true

# One seat in a hold on one date. Unique on (date, seat): a seat is in at
# most one hold at a time.
class TicketSeatHoldSeat < ApplicationRecord
  belongs_to :ticket_seat_hold, inverse_of: :hold_seats
  belongs_to :ticket_listing
  belongs_to :seat

  # A hold that was let go, or ran out, keeps its rows as its record; they
  # step aside when the seat is held again.
  before_validation :clear_let_go, on: :create

  validates :seat_id, uniqueness: { scope: :ticket_listing_id, message: "is already held on this date" }

  private

  def clear_let_go
    self.class.where(ticket_listing_id: ticket_listing_id, seat_id: seat_id).includes(:ticket_seat_hold).reject { |row| row.ticket_seat_hold.live? }.each(&:delete)
  end
end
