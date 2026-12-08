# frozen_string_literal: true

# Ticket sets (TicketSet): the colors their ticket types are drawn in, and
# the words for their seats.
module TicketSetsHelper
  # A ticket type's color in a set's bar and list, by its place in the set.
  TICKET_SET_COLORS = %w[#ec4899 #7c3aed #d97706 #0284c7 #059669 #e11d48 #4f46e5 #0d9488].freeze

  def ticket_set_color(index) = TICKET_SET_COLORS[index % TICKET_SET_COLORS.size]

  # "56 of 60 seats", "60 seats", or "No limit on seats".
  def ticket_set_seats_words(set)
    seats = set.seat_count
    return "No limit on seats" unless seats

    capacity = set.location_space&.capacity.to_i
    capacity.positive? ? "#{number_with_delimiter(seats)} of #{number_with_delimiter(capacity)} seats" : pluralize(number_with_delimiter(seats), "seat")
  end

  # A room's name with its seats: "Main Stage · 60 seats".
  def ticket_set_room_words(room)
    [ room.place_name, (room.capacity.to_i.positive? ? pluralize(number_with_delimiter(room.capacity), "seat") : nil) ].compact.join(" · ")
  end
end
