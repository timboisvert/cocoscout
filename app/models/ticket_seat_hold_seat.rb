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

  # A checkout that takes a held seat borrows it for as long as its own hold
  # lasts: the seat is the checkout's until lent_until, and the hold's again
  # after it if nobody paid. Paid, the row goes (sold!).
  scope :keeping, ->(at = Time.current) { where("ticket_seat_hold_seats.lent_until IS NULL OR ticket_seat_hold_seats.lent_until <= ?", at) }
  scope :lent, -> { where.not(lent_until: nil) }

  def self.lend!(rows, until_time)
    rows.update_all(lent_until: until_time, updated_at: Time.current)
  end

  # The seats were paid for: they leave the holds that lent them.
  def self.sold!(listing_id, seat_ids)
    lent.where(ticket_listing_id: listing_id, seat_id: seat_ids).delete_all if seat_ids.any?
  end

  # The checkout ended early: its seats go back to their holds now.
  def self.give_back!(listing_id, seat_ids)
    lent.where(ticket_listing_id: listing_id, seat_id: seat_ids).update_all(lent_until: nil, updated_at: Time.current) if seat_ids.any?
  end

  private

  def clear_let_go
    self.class.where(ticket_listing_id: ticket_listing_id, seat_id: seat_id).includes(:ticket_seat_hold).reject { |row| row.ticket_seat_hold.live? }.each(&:delete)
  end
end
