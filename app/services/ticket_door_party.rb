# frozen_string_literal: true

# One row of the guest list when you work the door: the people who arrive
# together. An order is one party until a ticket on it is transferred
# (TicketTransfers); then whoever received tickets is a party of their own,
# under their own name with the buyer's order code, and the buyer's party
# is what the buyer still holds, with a line saying where the rest went.
# What was purchased with the tickets (a bottle) stays with the buyer.
class TicketDoorParty
  BUYER = "buyer"

  attr_reader :order, :transfer, :tickets, :away

  # away: [[count, name], ...] what left the buyer's party, and to whom.
  def initialize(order, tickets:, transfer: nil, away: [], split: false)
    @order = order
    @tickets = tickets
    @transfer = transfer
    @away = away
    @split = split
  end

  # An order's parties: the buyer's first (left out once it holds nothing),
  # then one for each person who received tickets.
  def self.of(order)
    sold = order.tickets.select { |ticket| Ticket::SOLD_STATUSES.include?(ticket.status) }
    held = sold.select { |ticket| ticket.transferred? && ticket.transfer }
    return [ new(order, tickets: sold) ] if held.empty?

    by_person = held.group_by { |ticket| ticket.transfer.token }
    away = by_person.values.map { |tickets| [ tickets.size, tickets.first.transfer.to_name ] }
    parties = []
    kept = sold - held
    parties << new(order, tickets: kept, away: away, split: true) if kept.any? || order.ticket_order_items.any?(&:sold?)
    by_person.each_value { |tickets| parties << new(order, tickets: tickets, transfer: tickets.first.transfer, split: true) }
    parties
  end

  # The party a row's taps name (its key), or the whole order for a page
  # drawn before the ticket was transferred.
  def self.find(order, key)
    parties = of(order)
    parties.find { |party| party.key == key.presence } || (key.present? && parties.first) || new(order, tickets: parties.flat_map(&:tickets))
  end

  def self.of_ticket(ticket)
    of(ticket.ticket_order).find { |party| party.tickets.any? { |held| held.id == ticket.id } }
  end

  # Everyone tonight, alphabetical by the party's own name; nameless (a
  # sale with no name) last, by order.
  def self.all(orders)
    orders.flat_map { |order| of(order) }.sort_by { |party| [ (party.name.presence || "zzzz").downcase, party.order.id ] }
  end

  # nil while the order is one party.
  def key
    return nil unless @split

    transfer ? transfer.token : BUYER
  end

  def received? = transfer.present?

  def name = received? ? transfer.to_name : order.buyer_name.presence

  def email = received? ? transfer.to_email : order.buyer_email.presence

  def from_name = transfer&.from_name.presence || order.buyer_name.presence || "the buyer"

  # The phone's saved copy keeps one entry per party.
  def saved_id = received? ? "#{order.id}-#{transfer.token}" : order.id

  def items = received? ? [] : order.ticket_order_items.select(&:sold?)

  def access = received? || order.access_request.nil? || order.access_request.empty? ? nil : order.access_request.words

  # The lines under a row: where the buyer's other tickets went, or who
  # this person's came from.
  def notes
    return [ "Transferred by #{from_name}" ] if received?

    away.map { |count, to| "#{count} #{'ticket'.pluralize(count)} transferred to #{to}" }
  end

  # What the filter box matches: a search for the buyer finds the people
  # the buyer's tickets went to as well.
  def search
    [ name, email, order.code, (order.buyer_name if received?) ].compact_blank.join(" ").downcase
  end

  def line
    return nil if tickets.size < 2

    "#{tickets.count(&:checked_in?)} of #{tickets.size} checked in"
  end
end
