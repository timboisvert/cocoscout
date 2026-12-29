# frozen_string_literal: true

# One date's guest list, as the page for working the door saves it on the
# phone (door_controller.js) to work from with no connection: every party
# with its tickets (their codes, who holds them, the ticket type, the seat,
# in or not), what they bought to be handed over, the counts, and what a
# comp may still take. With since:, only the parties that changed after
# that time, and the ids of those that left the list.
#
# The codes of tickets no longer good (refunded, moved, never paid for) come
# along every time, so the phone can say so when one is scanned. A ticket
# that replaced another carries the replaced one's code too (codes), so the
# first email's code lets its holder in.
class TicketDoorGuestList
  # Changes are read from a little before the phone's time, so a change
  # saved while the last answer was being put together is never missed.
  OVERLAP = 10.seconds
  GONE_WORDS = { "reserved" => "This ticket was never paid for", "exchanged" => "This ticket moved to another date" }.freeze

  def initialize(listing, user, level:, helpers:)
    @listing = listing
    @user = user
    @level = level
    @helpers = helpers
  end

  def as_json(since: nil)
    as_of = Time.current
    show = @listing.show
    window = DoorTonight.window(show, @listing.organization.ticketing_profile)
    changed = since ? changed_orders(since) : nil
    listed = (changed || @listing.ticket_orders).paid_like.includes(:ticket_order_items, :access_request,
                                                                   tickets: [ :ticket_tier, :ticket_pass, :bundle_tier, :seat, :seat_section, { checked_in_by: :default_person } ])
                                                .order(Arel.sql("LOWER(COALESCE(NULLIF(ticket_orders.buyer_name, ''), 'zzzz')), ticket_orders.id")).to_a
    {
      listing: { id: @listing.id, title: @listing.display_title, starts_at: show.date_and_time.iso8601,
                 opens_at: window.begin.iso8601, closes_at: window.end.iso8601,
                 # The saved copy is dropped from the phone after this.
                 forget_at: (window.end + 12.hours).iso8601, seated: @listing.seated? },
      as_of: as_of.iso8601(6),
      full: since.nil?,
      counts: TicketDoor.new(@listing, @user).counts,
      comps: comps,
      selling: selling,
      orders: with_earlier_codes(listed).map { |order| party(order) },
      removed_order_ids: changed ? changed.where.not(id: listed.map(&:id)).pluck(:id) : [],
      gone: gone
    }
  end

  private

  # Orders that changed, or whose tickets or products did.
  def changed_orders(since)
    from = since - OVERLAP
    orders = @listing.ticket_orders
    orders.where("ticket_orders.updated_at > ?", from)
          .or(orders.where(id: Ticket.where(ticket_listing_id: @listing.id).where("tickets.updated_at > ?", from).select(:ticket_order_id)))
          .or(orders.where(id: @listing.ticket_order_items.where("ticket_order_items.updated_at > ?", from).select(:ticket_order_id)))
  end

  # The codes of the tickets each live ticket replaced: a code from the first
  # email scans as the ticket it became, with no connection too.
  def with_earlier_codes(orders)
    live = orders.flat_map { |order| order.tickets.select { |ticket| Ticket::SOLD_STATUSES.include?(ticket.status) }.map(&:id) }
    @earlier_codes = Ticket.earlier_codes(live)
    orders
  end

  def party(order)
    tickets = order.tickets.select { |ticket| Ticket::SOLD_STATUSES.include?(ticket.status) }
    {
      id: order.id, code: order.code, name: order.buyer_name.presence, email: order.buyer_email.presence,
      how: if order.channel == "comp" then "Comp"
           elsif order.channel.to_s.start_with?("door") then "Door"
           end,
      access: (order.access_request.words if order.access_request && !order.access_request.empty?),
      table: @helpers.party_table_words(@listing, tickets),
      tickets: tickets.sort_by { |ticket| [ -ticket.price_cents, ticket.id ] }.map do |ticket|
        { id: ticket.id, code: ticket.code, codes: @earlier_codes[ticket.id].presence, barcode: ticket.external_barcode.presence, holder: ticket.holder_name.presence,
          type: ticket.type_label, seat: ticket.seat_label, in: ticket.checked_in?,
          in_at: ticket.checked_in_at&.iso8601, in_by: ticket.checked_in_by&.person&.name.presence }
      end,
      items: order.ticket_order_items.select(&:sold?).map do |item|
        { id: item.id, label: item.label, quantity: item.quantity, delivered: item.fulfilled?,
          fulfill_url: @helpers.door_fulfill_path(@listing, item_id: item.id) }
      end
    }
  end

  # What a comp issued with no connection may take. A date sold by seat
  # needs the live seat map, so its comps need a connection.
  def comps
    allowed = TicketingDoorAccess.at_least?(@level, :box_office) && @listing.effective_comps_enabled && !@listing.seated? &&
              @listing.status != "canceled" && !@listing.show.canceled
    { allowed: allowed, left: @listing.comps_left }
  end

  # What selling with no connection may do (Tim, 2026-12-11): cash, and Scan
  # to pay with a link the phone makes itself, signed with this date's key
  # (DoorPay). Box office only, and like comps never on a date sold by seat.
  def selling
    allowed = TicketingDoorAccess.at_least?(@level, :box_office) && !@listing.seated? &&
              @listing.status != "canceled" && !@listing.show.canceled
    return { allowed: false } unless allowed

    { allowed: true, pay_key: DoorPay.key(@listing), pay_url: @helpers.door_pay_url(@listing) }
  end

  # Not the tickets a live ticket on this date replaced: their codes scan as
  # that ticket (with_earlier_codes). One replaced on another date is still
  # gone from this one.
  def gone
    here = Ticket.where(ticket_listing_id: @listing.id, status: Ticket::SOLD_STATUSES).select(:id)
    Ticket.where(ticket_listing_id: @listing.id).where.not(status: Ticket::SOLD_STATUSES)
          .where("tickets.replaced_by_id IS NULL OR tickets.replaced_by_id NOT IN (?)", here)
          .pluck(:code, :external_barcode, :status).map do |code, barcode, status|
      { code: code, barcode: barcode.presence, words: GONE_WORDS.fetch(status, "This ticket was refunded") }
    end
  end
end
